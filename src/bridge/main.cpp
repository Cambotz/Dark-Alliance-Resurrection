// DABridge - carries Dark Alliance's UDP game traffic over a WebRTC data channel.
//
// Bare-bones LAN test build (22 Dec 2026). The game only ever talks to this program on 127.0.0.1:
//   host <CODE>  : registers datools-v1-<CODE> on the PeerJS server; for each joiner, opens its own local
//                  UDP socket and forwards to the game on 127.0.0.1:7777
//   join <CODE>  : listens on 127.0.0.1:7790 for the game, dials datools-v1-<CODE>, and forwards
// One game datagram = one data-channel message, unordered, never resent (Unreal does its own resending).
// PeerJS's free public server (0.peerjs.com) is used only to introduce the two programs.
// Writes DABridge.log and bridge_status.txt next to the exe. No accounts, keys or relays.

#include <rtc/rtc.hpp>
#include <nlohmann/json.hpp>

#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#define MINIUPNP_STATICLIB
#define NATPMP_STATICLIB
#include <miniupnpc/miniupnpc.h>
#include <miniupnpc/upnpcommands.h>
#include <miniupnpc/upnperrors.h>
#include <natpmp.h>
#include <secp256k1.h>
#include <secp256k1_extrakeys.h>
#include <secp256k1_schnorrsig.h>
#include <mbedtls/sha256.h>
#include <mbedtls/gcm.h>
#include <mbedtls/base64.h>
#include <bcrypt.h>
#include <set>
#include <deque>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <map>
#include <mutex>
#include <random>
#include <string>
#include <thread>
#include <variant>

using json = nlohmann::json;
using namespace std::chrono_literals;

static const char *VERSION = "0.10";
static const std::string NS = "datools-v1-";
static std::string g_dir;           // folder of the exe
static std::mutex g_logMx;
static FILE *g_log = nullptr;

static void logf(const char *fmt, ...) {
	char buf[1024];
	va_list ap; va_start(ap, fmt); vsnprintf(buf, sizeof buf, fmt, ap); va_end(ap);
	SYSTEMTIME t; GetLocalTime(&t);
	std::lock_guard<std::mutex> lk(g_logMx);
	char line[1200];
	snprintf(line, sizeof line, "[%02d:%02d:%02d.%03d] %s\n", t.wHour, t.wMinute, t.wSecond, t.wMilliseconds, buf);
	fputs(line, stdout); fflush(stdout);
	if (g_log) { fputs(line, g_log); fflush(g_log); }
}

static std::string randomToken(size_t n, const char *alphabet) {
	static std::mt19937_64 rng{std::random_device{}() ^ (uint64_t)GetTickCount64()};
	std::string s; size_t len = strlen(alphabet);
	for (size_t i = 0; i < n; i++) s += alphabet[rng() % len];
	return s;
}

// ---------------- status file (read by the mod later) ----------------
static std::mutex g_stMx;
static std::string g_state = "starting", g_code, g_detail;
static std::atomic<int> g_peers{0};
static void writeStatus() {
	std::lock_guard<std::mutex> lk(g_stMx);
	std::string tmp = g_dir + "\\bridge_status.tmp", fin = g_dir + "\\bridge_status.txt";
	FILE *f = fopen(tmp.c_str(), "w");
	if (!f) return;
	fprintf(f, "DABRIDGE1|v=%s|pid=%lu|state=%s|code=%s|peers=%d|detail=%s\n", VERSION, GetCurrentProcessId(),
	        g_state.c_str(), g_code.c_str(), g_peers.load(), g_detail.c_str());
	fclose(f);
	MoveFileExA(tmp.c_str(), fin.c_str(), MOVEFILE_REPLACE_EXISTING);
}
static void setState(const std::string &st, const std::string &detail = "") {
	{ std::lock_guard<std::mutex> lk(g_stMx); g_state = st; g_detail = detail; }
	writeStatus();
	logf("[state] %s%s%s", st.c_str(), detail.empty() ? "" : " - ", detail.c_str());
}

// ---------------- traffic counters ----------------
struct Stats {
	std::atomic<uint64_t> toPeerPk{0}, toPeerB{0}, toGamePk{0}, toGameB{0}, dropped{0}, oversize{0};
	std::atomic<size_t> maxPk{0};
	void seen(size_t n) { size_t m = maxPk.load(); while (n > m && !maxPk.compare_exchange_weak(m, n)) {} }
} g_stats;

// ---------------- one tunnel = one data channel + one local UDP socket ----------------
struct Tunnel {
	std::string peerId;
	std::shared_ptr<rtc::PeerConnection> pc;
	std::shared_ptr<rtc::DataChannel> dc;
	std::shared_ptr<rtc::DataChannel> ctl;   // 23 Dec: reliable side channel for the mod's own messages
	SOCKET sock = INVALID_SOCKET;
	sockaddr_in gameAddr{};          // where packets for the game go
	std::atomic<bool> haveGameAddr{false};
	std::atomic<bool> stop{false};
	std::thread rx;
	bool lazyHost = false;
	std::mutex openMx;
	// 24 Dec 13:06 (approved): link watchdog. Both bridges PING each other on "ctl" every second; anything
	// heard from the other side (ping, pong, beacon, game packet) counts. Only enforced once the other side
	// has answered a ping at least once, so an older bridge (no pings) is never cut off.
	std::atomic<long long> lastHeardMs{0};
	std::atomic<bool> peerPings{false};
	std::atomic<bool> watchdogFired{false};
};
static long long nowMs() {
	return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}
// PING/PONG on the side channel; returns true if the message was one of them
static void onHello(std::shared_ptr<Tunnel> t, std::shared_ptr<rtc::DataChannel> c, const std::string &msg);
static bool handlePing(std::shared_ptr<Tunnel> t, std::shared_ptr<rtc::DataChannel> c, const std::string &msg) {
	if (msg.rfind("HELLO ", 0) == 0) { t->lastHeardMs = nowMs(); onHello(t, c, msg); return true; }
	if (msg == "PING") { t->lastHeardMs = nowMs(); t->peerPings = true; try { c->send(std::string("PONG")); } catch (...) {} return true; }
	if (msg == "PONG") { t->lastHeardMs = nowMs(); t->peerPings = true; return true; }
	return false;
}
static bool hostOpenToGame(std::shared_ptr<Tunnel> t);

static sockaddr_in loopback(uint16_t port) {
	sockaddr_in a{}; a.sin_family = AF_INET; a.sin_port = htons(port); a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	return a;
}

static SOCKET openUdpOn(in_addr ip, uint16_t bindPort);
static SOCKET openUdp(uint16_t bindPort) { in_addr lo; lo.s_addr = htonl(INADDR_LOOPBACK); return openUdpOn(lo, bindPort); }

// Where is the game listening? 22 Dec 22:17: the host game ignored packets sent to 127.0.0.1:7777, so look
// it up in Windows' UDP table (address + process) instead of assuming loopback. Logs what it finds.
static std::string ipStr(in_addr a) { char b[32]; inet_ntop(AF_INET, &a, b, sizeof b); return b; }
static std::string procName(DWORD pid) {
	std::string n = "?";
	HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
	if (h) {
		char p[MAX_PATH]; DWORD len = MAX_PATH;
		if (QueryFullProcessImageNameA(h, 0, p, &len)) { std::string s(p, len); auto i = s.find_last_of("\\/"); n = i == std::string::npos ? s : s.substr(i + 1); }
		CloseHandle(h);
	}
	return n;
}
static bool isGameExe(const std::string &n) {
	std::string l = n; for (auto &c : l) c = (char)tolower((unsigned char)c);
	return l.find("coth") != std::string::npos || l.find("darkalliance") != std::string::npos;
}
// 22 Dec 22:23: another program (not the game) holds 127.0.0.1:7777, so packets to 127.0.0.1 went to it.
// Pick the game's own socket by process name; if it listens on all addresses but something else owns
// 127.0.0.1:<port>, use 127.0.0.2 (also this PC only) to reach the game instead.
static bool findGameIPv4(uint16_t port, in_addr &out) {
	bool found = false, otherOnLoopback = false, anyFound = false;
	in_addr anyA{};
	in_addr gameA{};
	ULONG size = 0;
	GetExtendedUdpTable(nullptr, &size, FALSE, AF_INET, UDP_TABLE_OWNER_PID, 0);
	std::vector<char> buf(size + 1024);
	if (GetExtendedUdpTable(buf.data(), &size, FALSE, AF_INET, UDP_TABLE_OWNER_PID, 0) == NO_ERROR) {
		auto *t = (MIB_UDPTABLE_OWNER_PID *)buf.data();
		for (DWORD i = 0; i < t->dwNumEntries; i++) {
			if (ntohs((u_short)t->table[i].dwLocalPort) != port) continue;
			in_addr a; a.s_addr = t->table[i].dwLocalAddr;
			std::string name = procName(t->table[i].dwOwningPid);
			bool game = isGameExe(name);
			logf("[game] UDP %s:%d is open by %s (process %lu)%s", ipStr(a).c_str(), port, name.c_str(), t->table[i].dwOwningPid, game ? " <- the game" : "");
			if (game && !found) { gameA = a; found = true; }
			if (!game && a.s_addr == htonl(INADDR_ANY) && !anyFound) { anyA = a; anyFound = true; }
			else if (!game && a.s_addr == htonl(INADDR_LOOPBACK)) otherOnLoopback = true;
		}
	}
	if (!found && anyFound) { logf("[game] no socket named like the game - using the one open on all addresses"); gameA = anyA; found = true; }
	if (!found) { logf("[game] the game has no UDP port %d open over IPv4 (not hosting yet?)", port); return false; }
	if (gameA.s_addr == htonl(INADDR_ANY)) {
		inet_pton(AF_INET, otherOnLoopback ? "127.0.0.2" : "127.0.0.1", &gameA);
		if (otherOnLoopback) logf("[game] another program owns 127.0.0.1:%d - reaching the game on 127.0.0.2 instead", port);
	}
	out = gameA;
	return true;
}

static SOCKET openUdpOn(in_addr ip, uint16_t bindPort) {
	SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
	if (s == INVALID_SOCKET) return s;
	// a game socket that goes away must not kill our receive loop (Windows reports ICMP port-unreachable as an error)
	BOOL off = FALSE; DWORD ret = 0;
	WSAIoctl(s, _WSAIOW(IOC_VENDOR, 12) /*SIO_UDP_CONNRESET*/, &off, sizeof off, nullptr, 0, &ret, nullptr, nullptr);
	int big = 1 << 20; setsockopt(s, SOL_SOCKET, SO_RCVBUF, (char *)&big, sizeof big);
	DWORD tmo = 500; setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, (char *)&tmo, sizeof tmo);
	sockaddr_in a = loopback(bindPort);   // 127.0.0.1 unless the game itself is on a specific address
	a.sin_addr = ip;
	if (bind(s, (sockaddr *)&a, sizeof a) != 0) { closesocket(s); return INVALID_SOCKET; }
	return s;
}

// game -> peer
static void startRx(std::shared_ptr<Tunnel> t, bool learnGameAddr) {
	t->rx = std::thread([t, learnGameAddr] {
		std::vector<char> buf(65536);
		while (!t->stop) {
			sockaddr_in from{}; int fl = sizeof from;
			int n = recvfrom(t->sock, buf.data(), (int)buf.size(), 0, (sockaddr *)&from, &fl);
			if (n <= 0) continue;
			if (learnGameAddr) {
				if (!t->haveGameAddr || from.sin_port != t->gameAddr.sin_port) {
					t->gameAddr = from; t->haveGameAddr = true;
					logf("[tunnel] game is on 127.0.0.1:%d", ntohs(from.sin_port));
				}
			}
			g_stats.seen((size_t)n);
			if (!learnGameAddr && g_stats.toPeerPk == 0) logf("[tunnel] first packet back from the game (%d bytes) from port %d", n, ntohs(from.sin_port));
			auto dc = std::atomic_load(&t->dc);
			if (!dc || !dc->isOpen()) { g_stats.dropped++; continue; }
			if ((size_t)n > dc->maxMessageSize()) { g_stats.oversize++; continue; }
			// 24 Dec 11:30 (approved): 256 KB was many seconds of stale game packets on a slow hotspot (PC2 fell
			// 30-40 s behind). 32 KB is about a quarter of a second of game traffic; anything beyond is dropped.
			if (dc->bufferedAmount() > 32 * 1024) { g_stats.dropped++; continue; }   // never queue: late packets are useless
			try {
				dc->send(reinterpret_cast<const std::byte *>(buf.data()), (size_t)n);
				g_stats.toPeerPk++; g_stats.toPeerB += n;
			} catch (...) { g_stats.dropped++; }
		}
	});
}

// peer -> game
static void wireChannel(std::shared_ptr<Tunnel> t) {
	std::weak_ptr<Tunnel> wt = t;
	t->dc->onOpen([wt] {
		if (auto t = wt.lock()) { logf("[tunnel] channel open with %s (max message %zu bytes)", t->peerId.c_str(), t->dc->maxMessageSize()); }
	});
	t->dc->onClosed([wt] {
		if (auto t = wt.lock()) { logf("[tunnel] channel closed with %s", t->peerId.c_str()); }
	});
	t->dc->onMessage([wt](rtc::message_variant m) {
		auto t = wt.lock();
		if (!t || !std::holds_alternative<rtc::binary>(m)) return;
		auto &b = std::get<rtc::binary>(m);
		t->lastHeardMs = nowMs();
		if (t->lazyHost && t->sock == INVALID_SOCKET && !hostOpenToGame(t)) { g_stats.dropped++; return; }
		if (!t->haveGameAddr) { g_stats.dropped++; return; }
		sendto(t->sock, reinterpret_cast<const char *>(b.data()), (int)b.size(), 0, (sockaddr *)&t->gameAddr, sizeof t->gameAddr);
		g_stats.toGamePk++; g_stats.toGameB += b.size();
	});
}

// ---------------- host reachability: one fixed UDP port, opened on the home router (23 Dec, 0.4) ----------------
// The first internet test (phone hotspot -> home NBN) failed: both routers hand out a different public port per
// destination, so neither side could reach the other. The host now runs every joiner on ONE UDP port and asks
// its router to forward that port (UPnP IGD, else NAT-PMP). The opened public address is sent to each joiner as
// an extra route, so a joiner behind a strict router can reach the host directly. Removed again on exit.
struct PortMap {
	std::mutex mx;
	uint16_t localPort = 0;           // the bridge's ICE port on this PC
	std::string lanIp, extIp;         // this PC's LAN address, the router's public address
	uint16_t extPort = 0;             // the opened public port (0 = not opened)
	std::string how;                  // "UPnP" / "NAT-PMP"
	UPNPUrls urls{}; IGDdatas data{}; bool haveIgd = false;
} g_pm;

static bool udpPortFree(uint16_t port) {
	SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
	sockaddr_in a{}; a.sin_family = AF_INET; a.sin_port = htons(port); a.sin_addr.s_addr = htonl(INADDR_ANY);
	bool ok = bind(s, (sockaddr *)&a, sizeof a) == 0;
	closesocket(s);
	return ok;
}

static bool tryUpnp(uint16_t port) {
	int err = 0;
	UPNPDev *devs = upnpDiscover(2000, nullptr, nullptr, 0, 0, 2, &err);
	if (!devs) { logf("[router] UPnP: no router answered (error %d)", err); return false; }
	char lan[64] = "", wan[64] = "";
	int r = UPNP_GetValidIGD(devs, &g_pm.urls, &g_pm.data, lan, sizeof lan, wan, sizeof wan);
	freeUPNPDevlist(devs);
	if (r != 1) { logf("[router] UPnP: router found but not usable (result %d, its WAN address '%s')", r, wan); if (r > 0) FreeUPNPUrls(&g_pm.urls); return false; }
	g_pm.haveIgd = true;
	char ext[64] = "";
	UPNP_GetExternalIPAddress(g_pm.urls.controlURL, g_pm.data.first.servicetype, ext);
	std::string in = std::to_string(port);
	for (int i = 0; i < 10; i++) {
		std::string want = std::to_string(port + i);
		int e = UPNP_AddPortMapping(g_pm.urls.controlURL, g_pm.data.first.servicetype, want.c_str(), in.c_str(), lan,
		                            "Dark Alliance DATools bridge", "UDP", nullptr, "3600");
		if (e == UPNPCOMMAND_SUCCESS) {
			std::lock_guard<std::mutex> lk(g_pm.mx);
			g_pm.lanIp = lan; g_pm.extIp = ext; g_pm.extPort = (uint16_t)(port + i); g_pm.how = "UPnP";
			logf("[router] UPnP: router opened public %s:%s -> %s:%d (1 h, renewed)", ext, want.c_str(), lan, port);
			return true;
		}
		logf("[router] UPnP: router refused port %s: %d %s", want.c_str(), e, strupnperror(e));
		if (e != 718 /*ConflictInMappingEntry*/) break;
	}
	return false;
}

static bool tryNatPmp(uint16_t port) {
	natpmp_t n; natpmpresp_t resp; int r;
	if (initnatpmp(&n, 0, 0) < 0) { logf("[router] NAT-PMP: could not start"); return false; }
	auto wait = [&](natpmpresp_t &rs) {
		for (int i = 0; i < 40; i++) {
			r = readnatpmpresponseorretry(&n, &rs);
			if (r != NATPMP_TRYAGAIN) return r;
			Sleep(100);
		}
		return r;
	};
	sendpublicaddressrequest(&n);
	if (wait(resp) < 0) { logf("[router] NAT-PMP: router did not answer"); closenatpmp(&n); return false; }
	char ext[32]; inet_ntop(AF_INET, &resp.pnu.publicaddress.addr, ext, sizeof ext);
	sendnewportmappingrequest(&n, NATPMP_PROTOCOL_UDP, port, port, 3600);
	if (wait(resp) < 0) { logf("[router] NAT-PMP: mapping refused"); closenatpmp(&n); return false; }
	closenatpmp(&n);
	std::lock_guard<std::mutex> lk(g_pm.mx);
	g_pm.extIp = ext; g_pm.extPort = resp.pnu.newportmapping.mappedpublicport; g_pm.how = "NAT-PMP";
	logf("[router] NAT-PMP: router opened public %s:%d -> port %d", ext, g_pm.extPort, port);
	return true;
}

static void portMapStart(uint16_t port) {
	g_pm.localPort = port;
	std::thread([port] {
		bool ok = tryUpnp(port) || tryNatPmp(port);
		if (!ok) logf("[router] could not open a port on the router - joiners behind strict routers (mobile data) may not reach this game. Switching on UPnP in the router settings fixes that.");
		while (ok) {               // renew well before the 1 h lease ends
			std::this_thread::sleep_for(std::chrono::minutes(30));
			ok = (g_pm.how == "UPnP") ? tryUpnp(port) : tryNatPmp(port);
		}
	}).detach();
}

static void portMapStop() {
	std::lock_guard<std::mutex> lk(g_pm.mx);
	if (g_pm.extPort && g_pm.how == "UPnP" && g_pm.haveIgd) {
		std::string ext = std::to_string(g_pm.extPort);
		UPNP_DeletePortMapping(g_pm.urls.controlURL, g_pm.data.first.servicetype, ext.c_str(), "UDP", nullptr);
		logf("[router] UPnP: public port %s closed again", ext.c_str());
	}
	g_pm.extPort = 0;
}

// the opened address as an ICE route the joiner can try (sent right after the host's first own route)
static std::string mappedCandidate() {
	std::lock_guard<std::mutex> lk(g_pm.mx);
	if (!g_pm.extPort || g_pm.extIp.empty()) return "";
	return "candidate:9 1 UDP 1694498815 " + g_pm.extIp + " " + std::to_string(g_pm.extPort) + " typ srflx raddr " +
	       (g_pm.lanIp.empty() ? std::string("0.0.0.0") : g_pm.lanIp) + " rport " + std::to_string(g_pm.localPort);
}

// ---------------- signalling (PeerJS protocol) ----------------
struct App {
	bool host = false;
	std::string code, myId, signalHost = "0.peerjs.com", gameIp;
	uint16_t gamePort = 7777, listenPort = 7790;
	rtc::Configuration cfg;
	std::shared_ptr<rtc::WebSocket> ws;
	std::mutex mx;
	std::map<std::string, std::shared_ptr<Tunnel>> tunnels;   // by connectionId
	std::shared_ptr<Tunnel> joinTunnel;
	std::atomic<bool> registered{false};
	std::atomic<bool> retryJoin{false};
	std::string modVer;                       // 24 Dec 22:21: --modver, checked against the other side (HELLO)
	std::atomic<bool> noRetry{false};         // set when the versions don't match: stop dialling
	std::chrono::steady_clock::time_point startedAt = std::chrono::steady_clock::now(), joinStartedAt;
	std::atomic<bool> joinAnswered{false};
} g;

static void closeTunnel(std::shared_ptr<Tunnel> t) {
	if (!t) return;
	t->stop = true;
	if (t->rx.joinable() && t->rx.get_id() != std::this_thread::get_id()) t->rx.join();
	if (t->sock != INVALID_SOCKET) { closesocket(t->sock); t->sock = INVALID_SOCKET; }
	try { if (t->dc) t->dc->close(); } catch (...) {}
	try { if (t->pc) t->pc->close(); } catch (...) {}
}

// 24 Dec 10:17 (approved): when a joiner drops and dials back, the host game must see packets from the SAME
// local port, or it treats them as a new player and the old one never returns (PC1 sat on a loading screen).
// A dead joiner's socket is kept ("parked") for PARK_SECONDS and handed back if the same joiner returns.
static const int PARK_SECONDS = 60;
struct Parked { SOCKET sock; sockaddr_in gameAddr; std::chrono::steady_clock::time_point until; };
static std::mutex g_parkMx;
static std::map<std::string, Parked> g_parked;   // by joiner id
static void parkTunnel(std::shared_ptr<Tunnel> t) {
	if (!t) return;
	t->stop = true;
	if (t->rx.joinable() && t->rx.get_id() != std::this_thread::get_id()) t->rx.join();
	SOCKET s = INVALID_SOCKET;
	{ std::lock_guard<std::mutex> lk(t->openMx); s = t->sock; t->sock = INVALID_SOCKET; }
	if (s != INVALID_SOCKET) {
		std::lock_guard<std::mutex> lk(g_parkMx);
		auto old = g_parked.find(t->peerId);
		if (old != g_parked.end() && old->second.sock != s) closesocket(old->second.sock);
		g_parked[t->peerId] = {s, t->gameAddr, std::chrono::steady_clock::now() + std::chrono::seconds(PARK_SECONDS)};
		sockaddr_in me{}; int ml = sizeof me; getsockname(s, (sockaddr *)&me, &ml);
		logf("[tunnel] %s gone - keeping its local port %d for %d s in case it comes back", t->peerId.c_str(), ntohs(me.sin_port), PARK_SECONDS);
	}
	try { if (t->dc) t->dc->close(); } catch (...) {}
	try { if (t->pc) t->pc->close(); } catch (...) {}
}
static void expireParked() {
	auto now = std::chrono::steady_clock::now();
	std::lock_guard<std::mutex> lk(g_parkMx);
	for (auto it = g_parked.begin(); it != g_parked.end();) {
		if (now >= it->second.until) {
			logf("[tunnel] %s did not come back within %d s - closing its local port", it->first.c_str(), PARK_SECONDS);
			closesocket(it->second.sock); it = g_parked.erase(it);
		} else ++it;
	}
}

static void nostrSend(const json &j);
static void wsSend(const json &j) {
	auto ws = g.ws;
	if (ws && ws->isOpen()) ws->send(j.dump());
	if (j.value("type", "") != "HEARTBEAT") nostrSend(j);
}

// 23 Dec 19:31: the first real internet test (phone hotspot) could not find a direct route. Log every route
// candidate each side offers (host = own address, srflx = public address seen by STUN) and the route chosen.
static const char *candType(const rtc::Candidate &c) {
	switch (c.type()) {
	case rtc::Candidate::Type::Host: return "host";
	case rtc::Candidate::Type::ServerReflexive: return "public (STUN)";
	case rtc::Candidate::Type::PeerReflexive: return "peer-reflexive";
	case rtc::Candidate::Type::Relayed: return "relay";
	default: return "?";
	}
}
static std::string candDesc(const rtc::Candidate &c) {
	std::string a = c.address().value_or("?"), proto = c.candidate().find(" tcp ") != std::string::npos ? "tcp" : "udp";
	return std::string(candType(c)) + " " + a + ":" + std::to_string(c.port().value_or(0)) + " " + proto;
}
static const int PREDICT_PORTS = 12;
static const int WATCHDOG_MS = 5000;
static void hookPc(std::shared_ptr<Tunnel> t, const std::string &connId) {
	std::string dst = t->peerId;
	auto sentMapped = std::make_shared<std::atomic<bool>>(false);
	t->pc->onLocalCandidate([dst, connId, sentMapped](rtc::Candidate c) {
		logf("[route] mine: %s", candDesc(c).c_str());
		// 24 Dec 09:25 (approved): mobile networks give a NEW public port for every destination, usually the next
		// few numbers after the one STUN saw. A joiner also offers the next PREDICT_PORTS ports as routes, so
		// the host tries them all and its router lets the real one through. Only the joiner does this.
		if (!g.host && c.type() == rtc::Candidate::Type::ServerReflexive && c.address() && c.port()) {
			std::string ip = *c.address(); int base = (int)*c.port();
			for (int k = 1; k <= PREDICT_PORTS && base + k <= 65535; k++) {
				std::string pc = "candidate:" + std::to_string(100 + k) + " 1 UDP " + std::to_string(1677721600 - k) + " " + ip + " " +
				                 std::to_string(base + k) + " typ srflx raddr 0.0.0.0 rport 0";
				wsSend({{"type", "CANDIDATE"}, {"dst", dst},
				        {"payload", {{"type", "data"}, {"connectionId", connId},
				                     {"candidate", {{"candidate", pc}, {"sdpMid", c.mid()}, {"sdpMLineIndex", 0}}}}}});
			}
			logf("[route] mine: guessed public ports %s:%d-%d (sent to %s)", ip.c_str(), base + 1, base + PREDICT_PORTS, dst.c_str());
		}
		if (g.host && !sentMapped->exchange(true)) {
			std::string mc = mappedCandidate();
			if (!mc.empty()) {
				wsSend({{"type", "CANDIDATE"}, {"dst", dst},
				        {"payload", {{"type", "data"}, {"connectionId", connId},
				                     {"candidate", {{"candidate", mc}, {"sdpMid", c.mid()}, {"sdpMLineIndex", 0}}}}}});
				logf("[route] mine: router-opened %s (sent to %s)", mc.substr(mc.find("UDP ") + 15).c_str(), dst.c_str());
			}
		}
		wsSend({{"type", "CANDIDATE"}, {"dst", dst},
		        {"payload", {{"type", "data"}, {"connectionId", connId},
		                     {"candidate", {{"candidate", std::string(c)}, {"sdpMid", c.mid()}, {"sdpMLineIndex", 0}}}}}});
	});
	t->pc->onStateChange([dst](rtc::PeerConnection::State s) {
		const char *n[] = {"new", "connecting", "connected", "disconnected", "failed", "closed"};
		logf("[webrtc] %s: %s", dst.c_str(), n[(int)s]);
		if (s == rtc::PeerConnection::State::Connected) {
			std::shared_ptr<Tunnel> tt;
			{ std::lock_guard<std::mutex> lk(g.mx); for (auto &kv : g.tunnels) if (kv.second->peerId == dst) tt = kv.second; }
			rtc::Candidate l, r;
			if (tt && tt->pc->getSelectedCandidatePair(&l, &r)) logf("[route] chosen: %s  <->  %s", candDesc(l).c_str(), candDesc(r).c_str());
		}
		if (s == rtc::PeerConnection::State::Failed) {
			if (g.host) logf("[webrtc] could not reach %s directly", dst.c_str());
			else { setState("waiting", "could not reach the host directly - trying again"); g.retryJoin = true; }
		}
		if (!g.host && s == rtc::PeerConnection::State::Closed) g.retryJoin = true;
	});
	t->pc->onGatheringStateChange([dst](rtc::PeerConnection::GatheringState s) {
		if (s == rtc::PeerConnection::GatheringState::Complete) logf("[webrtc] %s: route candidates gathered", dst.c_str());
	});
}

// 24 Dec 22:21 (approved): VERSION CHECK. The joiner says "HELLO bridge=<v> mod=<v>" as soon as the side
// channel opens; the host answers with its own versions ("... reply"). Different mod versions: the joiner
// stops (status "failed", which the mod shows on the join page) and the host drops that joiner. A side that
// doesn't send its mod version (older bridge, or no --modver) is not checked.
static std::string helloField(const std::string &msg, const std::string &k) {
	auto i = msg.find(" " + k + "="); if (i == std::string::npos) return "";
	i += k.size() + 2; auto e = msg.find(' ', i); return msg.substr(i, e == std::string::npos ? std::string::npos : e - i);
}
static void onHello(std::shared_ptr<Tunnel> t, std::shared_ptr<rtc::DataChannel> c, const std::string &msg) {
	std::string theirMod = helloField(msg, "mod"), theirBridge = helloField(msg, "bridge");
	bool mismatch = !theirMod.empty() && !g.modVer.empty() && theirMod != g.modVer;
	if (g.host) {
		logf("[version] %s: bridge %s, DATools %s (this PC: %s)%s", t->peerId.c_str(), theirBridge.c_str(), theirMod.empty() ? "?" : theirMod.c_str(),
		     g.modVer.empty() ? "?" : g.modVer.c_str(), mismatch ? " - DIFFERENT, dropping this joiner" : "");
		try { c->send(std::string("HELLO bridge=") + VERSION + " mod=" + g.modVer + " reply"); } catch (...) {}
		if (mismatch) { auto pc = t->pc; std::thread([pc] { std::this_thread::sleep_for(2s); try { pc->close(); } catch (...) {} }).detach(); }
	} else if (msg.find(" reply") != std::string::npos) {
		logf("[version] host: bridge %s, DATools %s (this PC: %s)%s", theirBridge.c_str(), theirMod.empty() ? "?" : theirMod.c_str(),
		     g.modVer.empty() ? "?" : g.modVer.c_str(), mismatch ? " - DIFFERENT, not joining" : " - ok");
		if (mismatch) {
			g.noRetry = true;
			setState("failed", "version mismatch: host has DATools " + theirMod + ", this PC has " + g.modVer);
			auto pc = t->pc; std::thread([pc] { std::this_thread::sleep_for(500ms); try { pc->close(); } catch (...) {} }).detach();
		}
	}
}

static void startJoin() {
	auto t = std::make_shared<Tunnel>();
	t->peerId = NS + g.code;
	t->sock = openUdp(g.listenPort);
	if (t->sock == INVALID_SOCKET) { setState("failed", "port 7790 on 127.0.0.1 is in use"); return; }
	t->pc = std::make_shared<rtc::PeerConnection>(g.cfg);
	std::string connId = "dc_" + randomToken(12, "abcdefghijklmnopqrstuvwxyz0123456789");
	hookPc(t, connId);
	t->pc->onLocalDescription([t, connId](rtc::Description d) {
		wsSend({{"type", "OFFER"}, {"dst", t->peerId},
		        {"payload", {{"type", "data"}, {"connectionId", connId}, {"label", "ue"}, {"reliable", false},
		                     {"serialization", "raw"}, {"sdp", {{"type", d.typeString()}, {"sdp", std::string(d)}}}}}});
		logf("[signal] offer sent to %s", t->peerId.c_str());
	});
	rtc::DataChannelInit init;
	init.reliability.unordered = true;
	init.reliability.maxRetransmits = 0u;
	t->dc = t->pc->createDataChannel("ue", init);
	wireChannel(t);
	// 23 Dec: "camp is back online" over the internet. The host bridge forwards the mod's LAN beacon line here;
	// it is handed to this PC's own LAN discovery (UDP 127.0.0.1:7787), so the mod's follow-the-host logic
	// hears the host exactly as it does on a LAN.
	t->ctl = t->pc->createDataChannel("ctl");
	t->ctl->onOpen([wc = std::weak_ptr<rtc::DataChannel>(t->ctl)] {
		auto c = wc.lock(); if (!c) return;
		try { c->send(std::string("HELLO bridge=") + VERSION + " mod=" + g.modVer); } catch (...) {}
	});
	std::weak_ptr<Tunnel> wtc = t;
	t->ctl->onMessage([wtc](rtc::message_variant m) {
		if (!std::holds_alternative<std::string>(m)) return;
		const std::string &msg = std::get<std::string>(m);
		auto tt = wtc.lock();
		if (tt) { tt->lastHeardMs = nowMs(); auto c = std::atomic_load(&tt->ctl); if (c && handlePing(tt, c, msg)) return; }
		if (msg.rfind("BEACON ", 0) != 0) return;
		std::string line = msg.substr(7);
		static SOCKET bs = INVALID_SOCKET;
		static std::string lastLine;
		if (bs == INVALID_SOCKET) bs = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
		sockaddr_in to = loopback(7787);
		sendto(bs, line.c_str(), (int)line.size(), 0, (sockaddr *)&to, sizeof to);
		if (line != lastLine) { lastLine = line; logf("[ctl] host camp is online: %s", line.c_str()); }
	});
	startRx(t, true);
	{ std::lock_guard<std::mutex> lk(g.mx); g.tunnels[connId] = t; g.joinTunnel = t; }
	g.joinStartedAt = std::chrono::steady_clock::now(); g.joinAnswered = false;
	setState("joining", "code " + g.code);
}

static void startRx(std::shared_ptr<Tunnel> t, bool learnGameAddr);
static bool hostOpenToGame(std::shared_ptr<Tunnel> t) {
	std::lock_guard<std::mutex> lk(t->openMx);
	if (t->sock != INVALID_SOCKET) return true;
	{
		std::lock_guard<std::mutex> lk(g_parkMx);
		auto it = g_parked.find(t->peerId);
		if (it != g_parked.end()) {
			t->sock = it->second.sock; t->gameAddr = it->second.gameAddr; t->haveGameAddr = true;
			g_parked.erase(it);
			sockaddr_in me{}; int ml = sizeof me; getsockname(t->sock, (sockaddr *)&me, &ml);
			logf("[tunnel] %s came back - reusing its local port %d, so the game sees the same player", t->peerId.c_str(), ntohs(me.sin_port));
			startRx(t, false);
			return true;
		}
	}
	static std::chrono::steady_clock::time_point lastTry;
	auto now = std::chrono::steady_clock::now();
	if (now - lastTry < 2s) return false;
	lastTry = now;
	in_addr gip; gip.s_addr = htonl(INADDR_LOOPBACK);
	if (!g.gameIp.empty()) inet_pton(AF_INET, g.gameIp.c_str(), &gip);
	else if (!findGameIPv4(g.gamePort, gip)) return false;            // the game isn't hosting yet
	SOCKET s = openUdpOn(gip, 0);
	if (s == INVALID_SOCKET) { logf("[tunnel] could not open a local socket on %s", ipStr(gip).c_str()); return false; }
	t->gameAddr = loopback(g.gamePort); t->gameAddr.sin_addr = gip; t->haveGameAddr = true;
	sockaddr_in me{}; int ml = sizeof me; getsockname(s, (sockaddr *)&me, &ml);
	logf("[tunnel] %s: packets go to the game at %s:%d from %s:%d", t->peerId.c_str(), ipStr(gip).c_str(), g.gamePort, ipStr(me.sin_addr).c_str(), ntohs(me.sin_port));
	t->sock = s;
	startRx(t, false);
	return true;
}

static void onOffer(const std::string &src, const json &p) {
	std::string connId = p.value("connectionId", "");
	if (connId.empty() || !p.contains("sdp")) return;
	{   // the same joiner dialling again: park its old tunnel now, so its port is ready for the new one
		std::vector<std::shared_ptr<Tunnel>> old;
		{
			std::lock_guard<std::mutex> lk(g.mx);
			for (auto it = g.tunnels.begin(); it != g.tunnels.end();) {
				if (it->second->peerId == src) { old.push_back(it->second); it = g.tunnels.erase(it); } else ++it;
			}
		}
		for (auto &o : old) parkTunnel(o);
	}
	auto t = std::make_shared<Tunnel>();
	t->peerId = src;
	t->lazyHost = true;   // the game's socket is looked up when the first packet for it arrives (it may host later)
	t->pc = std::make_shared<rtc::PeerConnection>(g.cfg);
	hookPc(t, connId);
	t->pc->onLocalDescription([src, connId](rtc::Description d) {
		wsSend({{"type", "ANSWER"}, {"dst", src},
		        {"payload", {{"type", "data"}, {"connectionId", connId}, {"sdp", {{"type", d.typeString()}, {"sdp", std::string(d)}}}}}});
		logf("[signal] answer sent to %s", src.c_str());
	});
	std::weak_ptr<Tunnel> wt = t;
	t->pc->onDataChannel([wt](std::shared_ptr<rtc::DataChannel> dc) {
		auto t = wt.lock(); if (!t) return;
		if (dc->label() == "ctl") {
			std::atomic_store(&t->ctl, dc);
			std::weak_ptr<Tunnel> wt2 = t;
			std::weak_ptr<rtc::DataChannel> wdc = dc;
			dc->onMessage([wt2, wdc](rtc::message_variant m) {
				auto tt = wt2.lock(); auto c = wdc.lock();
				if (!tt || !c || !std::holds_alternative<std::string>(m)) return;
				tt->lastHeardMs = nowMs();
				handlePing(tt, c, std::get<std::string>(m));
			});
			logf("[ctl] side channel open with %s", t->peerId.c_str());
			return;
		}
		if (dc->label() != "ue") { logf("[tunnel] ignoring channel '%s'", dc->label().c_str()); return; }
		std::atomic_store(&t->dc, dc); wireChannel(t);
		if (dc->isOpen()) { logf("[tunnel] channel open with %s", t->peerId.c_str()); }
	});
	{ std::lock_guard<std::mutex> lk(g.mx); g.tunnels[connId] = t; }
	logf("[signal] offer from %s - answering", src.c_str());
	auto sdp = p["sdp"];
	t->pc->setRemoteDescription(rtc::Description(sdp.value("sdp", ""), sdp.value("type", "offer")));
}

// 24 Dec 22:21: the same introduction can now arrive twice (PeerJS and the Nostr backup). Handle each once.
static std::mutex g_seenMx;
static std::set<std::string> g_seen;
static std::deque<std::string> g_seenOrder;
static bool seenBefore(const std::string &key) {
	std::lock_guard<std::mutex> lk(g_seenMx);
	if (g_seen.count(key)) return true;
	g_seen.insert(key); g_seenOrder.push_back(key);
	if (g_seenOrder.size() > 500) { g_seen.erase(g_seenOrder.front()); g_seenOrder.pop_front(); }
	return false;
}
static bool nostrUp();
static void onMessage(const std::string &text) {
	json j = json::parse(text, nullptr, false);
	if (j.is_discarded()) return;
	std::string type = j.value("type", ""), src = j.value("src", "");
	json p = j.contains("payload") ? j["payload"] : json::object();
	if ((type == "OFFER" || type == "ANSWER" || type == "CANDIDATE") && seenBefore(type + "|" + src + "|" + p.dump())) return;
	if (type == "OPEN") {
		g.registered = true;
		logf("[signal] registered on %s as %s", g.signalHost.c_str(), g.myId.c_str());
		bool have; { std::lock_guard<std::mutex> lk(g.mx); have = (bool)g.joinTunnel; }
		if (g.host) setState("hosting", "code " + g.code); else if (!have) startJoin();
	} else if (type == "ID-TAKEN") {
		setState("failed", g.host ? "code " + g.code + " is already hosted" : "id clash, restart");
	} else if (type == "ERROR" || type == "INVALID-KEY") {
		setState("failed", "server: " + (p.is_object() ? p.value("msg", text) : text));
	} else if (type == "OFFER" && g.host) {
		onOffer(src, p);
	} else if (type == "ANSWER" && !g.host) {
		std::shared_ptr<Tunnel> t; { std::lock_guard<std::mutex> lk(g.mx); t = g.joinTunnel; }
		if (t && p.contains("sdp")) {
			g.joinAnswered = true;
			logf("[signal] answer from %s", src.c_str());
			t->pc->setRemoteDescription(rtc::Description(p["sdp"].value("sdp", ""), p["sdp"].value("type", "answer")));
		}
	} else if (type == "CANDIDATE") {
		std::shared_ptr<Tunnel> t;
		{ std::lock_guard<std::mutex> lk(g.mx); auto it = g.tunnels.find(p.value("connectionId", "")); if (it != g.tunnels.end()) t = it->second; }
		if (t && p.contains("candidate")) {
			auto c = p["candidate"];
			try {
				rtc::Candidate rc(c.value("candidate", ""), c.value("sdpMid", "0"));
				rc.resolve(rtc::Candidate::ResolveMode::Simple);
				logf("[route] theirs: %s", candDesc(rc).c_str());
				t->pc->addRemoteCandidate(rc);
			} catch (...) {}
		}
	} else if (type == "EXPIRE") {
		// with the backup up, the host may be reachable there even if PeerJS doesn't know it: let the
		// no-answer timer decide instead of re-dialling every 5 s (which would cut that attempt short)
		if (!g.host && nostrUp()) logf("[signal] PeerJS doesn't know code %s - waiting for an answer through the backup", g.code.c_str());
		else if (!g.host) { setState("waiting", "no game hosted with code " + g.code + " yet - trying again every 5 s"); g.retryJoin = true; }
	} else if (type == "LEAVE") {
		logf("[signal] %s left", src.c_str());
	}
}


// ---------------- backup introductions: Nostr relays (24 Dec 22:21, approved) ----------------
// PeerJS's one public server is a single point of failure for new joins (it was down on 24 Dec). Every
// introduction message is ALSO sent through several public Nostr relays (free, no account), and both
// sides listen on both; whichever copy arrives first is used (seenBefore drops the other). The messages
// are encrypted with a key made from the game code (AES-256-GCM), so the relays only see noise, and are
// "ephemeral" (kind 25050): relays pass them on to whoever is listening and do not store them. Each
// bridge run makes a throwaway signing key. Nothing about the game connection itself changes.
// 24 Dec 23:43: relay.nostr.band never answered (TCP connection failed); relay.damus.io rate-limited the
// burst of one event per route candidate - messages are now batched (nostrFlush), one event per ~0.3 s.
static const char *NOSTR_RELAYS[] = { "relay.damus.io", "nos.lol", "relay.primal.net", "nostr.mom", "offchain.pub" };
static const int NOSTR_KIND = 25050;
struct NRelay { std::string host; std::shared_ptr<rtc::WebSocket> ws; std::atomic<bool> live{false}; std::atomic<int> sent{0}, got{0}; };
static struct {
	secp256k1_context *ctx = nullptr;
	secp256k1_keypair kp;
	std::string pubHex, myTopic;
	unsigned char key[32];
	std::vector<std::unique_ptr<NRelay>> relays;
	std::atomic<bool> loggedUp{false};
} N;
static std::string hexOf(const unsigned char *b, size_t n) { static const char *h = "0123456789abcdef"; std::string o; for (size_t i = 0; i < n; i++) { o += h[b[i] >> 4]; o += h[b[i] & 15]; } return o; }
static void sha256(const std::string &in, unsigned char out[32]) { mbedtls_sha256((const unsigned char *)in.data(), in.size(), out, 0); }
static void randomBytes(unsigned char *b, size_t n) { BCryptGenRandom(nullptr, b, (ULONG)n, BCRYPT_USE_SYSTEM_PREFERRED_RNG); }
static std::string topicOf(const std::string &id) { unsigned char h[32]; sha256("datools-v1-topic|" + id, h); return "dt1" + hexOf(h, 16); }
static bool nostrUp() { for (auto &r : N.relays) if (r->live) return true; return false; }
static std::string b64(const std::vector<unsigned char> &v) {
	size_t ol = 0; mbedtls_base64_encode(nullptr, 0, &ol, v.data(), v.size());
	std::string o(ol, '\0'); mbedtls_base64_encode((unsigned char *)&o[0], ol, &ol, v.data(), v.size()); o.resize(ol); return o;
}
static bool unb64(const std::string &s, std::vector<unsigned char> &v) {
	size_t ol = 0; mbedtls_base64_decode(nullptr, 0, &ol, (const unsigned char *)s.data(), s.size());
	v.resize(ol); if (mbedtls_base64_decode(v.data(), ol, &ol, (const unsigned char *)s.data(), s.size()) != 0) return false; v.resize(ol); return true;
}
static std::string seal(const std::string &plain) {
	unsigned char iv[12]; randomBytes(iv, 12);
	std::vector<unsigned char> out(12 + plain.size() + 16);
	memcpy(out.data(), iv, 12);
	mbedtls_gcm_context c; mbedtls_gcm_init(&c); mbedtls_gcm_setkey(&c, MBEDTLS_CIPHER_ID_AES, N.key, 256);
	mbedtls_gcm_crypt_and_tag(&c, MBEDTLS_GCM_ENCRYPT, plain.size(), iv, 12, nullptr, 0, (const unsigned char *)plain.data(), out.data() + 12, 16, out.data() + 12 + plain.size());
	mbedtls_gcm_free(&c);
	return b64(out);
}
static bool unseal(const std::string &box, std::string &plain) {
	std::vector<unsigned char> v; if (!unb64(box, v) || v.size() < 28) return false;
	size_t n = v.size() - 28; plain.assign(n, '\0');
	mbedtls_gcm_context c; mbedtls_gcm_init(&c); mbedtls_gcm_setkey(&c, MBEDTLS_CIPHER_ID_AES, N.key, 256);
	int rc = mbedtls_gcm_auth_decrypt(&c, n, v.data(), 12, nullptr, 0, v.data() + 12 + n, 16, v.data() + 12, (unsigned char *)&plain[0]);
	mbedtls_gcm_free(&c);
	return rc == 0;
}
static json nostrEvent(const std::string &topic, const std::string &content) {
	long long at = (long long)time(nullptr);
	json tags = json::array({ json::array({ "t", topic }) });
	std::string ser = json::array({ 0, N.pubHex, at, NOSTR_KIND, tags, content }).dump();
	unsigned char id[32]; sha256(ser, id);
	unsigned char sig[64], aux[32]; randomBytes(aux, 32);
	secp256k1_schnorrsig_sign32(N.ctx, sig, id, &N.kp, aux);
	return { {"id", hexOf(id, 32)}, {"pubkey", N.pubHex}, {"created_at", at}, {"kind", NOSTR_KIND}, {"tags", tags}, {"content", content}, {"sig", hexOf(sig, 64)} };
}
static std::mutex g_nqMx;
static std::map<std::string, json> g_nq;   // per destination: messages waiting to go out as one event
static void nostrSend(const json &j) {
	if (N.relays.empty()) return;
	std::string dst = j.value("dst", "");
	if (dst.empty()) return;
	json m = j; m["src"] = g.myId;
	std::lock_guard<std::mutex> lk(g_nqMx);
	auto &q = g_nq[dst]; if (!q.is_array()) q = json::array();
	q.push_back(m);
}
static void nostrFlush() {   // from the main loop every 250 ms: one event per destination with everything queued
	std::map<std::string, json> out;
	{ std::lock_guard<std::mutex> lk(g_nqMx); out.swap(g_nq); }
	for (auto &kv : out) {
		std::string ev = json::array({ "EVENT", nostrEvent(topicOf(kv.first), seal(kv.second.dump())) }).dump();
		for (auto &r : N.relays) if (r->live && r->ws && r->ws->isOpen()) { try { r->ws->send(ev); r->sent++; } catch (...) {} }
	}
}
static void nostrOnText(NRelay *r, const std::string &text) {
	json a = json::parse(text, nullptr, false);
	if (a.is_discarded() || !a.is_array() || a.empty()) return;
	std::string kind = a[0].is_string() ? a[0].get<std::string>() : "";
	if (kind == "EVENT" && a.size() >= 3 && a[2].is_object()) {
		const json &e = a[2];
		if (e.value("created_at", 0LL) < (long long)time(nullptr) - 120) return;
		std::string plain;
		if (!unseal(e.value("content", ""), plain)) return;           // not ours, or another code
		json all = json::parse(plain, nullptr, false);
		if (all.is_discarded()) return;
		if (!all.is_array()) all = json::array({ all });
		for (auto &m : all) {
			if (!m.is_object() || m.value("dst", "") != g.myId || m.value("src", "") == g.myId) continue;
			if (r->got++ == 0) logf("[backup] first message through %s (%s from %s)", r->host.c_str(), m.value("type", "?").c_str(), m.value("src", "?").c_str());
			onMessage(m.dump());
		}
	} else if (kind == "OK" && a.size() >= 4 && a[2].is_boolean() && !a[2].get<bool>()) {
		static std::atomic<int> refusals{0};
		if (refusals++ < 6) logf("[backup] %s refused a message: %s", r->host.c_str(), a[3].is_string() ? a[3].get<std::string>().c_str() : "?");
	} else if (kind == "NOTICE" || kind == "CLOSED") {
		logf("[backup] %s says: %s", r->host.c_str(), a.dump().substr(0, 200).c_str());
	}
}
static void nostrOpen(NRelay *r) {
	r->live = false;
	r->ws = std::make_shared<rtc::WebSocket>();
	r->ws->onOpen([r] {
		json filter = { {"kinds", json::array({ NOSTR_KIND })}, {"#t", json::array({ N.myTopic })}, {"since", (long long)time(nullptr) - 30} };
		try { r->ws->send(json::array({ "REQ", "dt", filter }).dump()); } catch (...) {}
		r->live = true;
		logf("[backup] listening on %s", r->host.c_str());
		if (!N.loggedUp.exchange(true) && g.host && !g.registered) setState("hosting", "code " + g.code + " (backup introductions)");
	});
	r->ws->onClosed([r] { if (r->live.exchange(false)) logf("[backup] %s closed", r->host.c_str()); });
	r->ws->onError([r](std::string e) { static std::atomic<int> n{0}; if (n++ < 10) logf("[backup] %s: %s", r->host.c_str(), e.c_str()); });
	r->ws->onMessage([r](rtc::message_variant m) { if (std::holds_alternative<std::string>(m)) nostrOnText(r, std::get<std::string>(m)); });
	try { r->ws->open("wss://" + r->host); } catch (...) {}
}
static void nostrStart() {
	N.ctx = secp256k1_context_create(SECP256K1_CONTEXT_NONE);
	unsigned char sk[32];
	do { randomBytes(sk, 32); } while (!secp256k1_keypair_create(N.ctx, &N.kp, sk));
	secp256k1_xonly_pubkey xp; secp256k1_keypair_xonly_pub(N.ctx, &xp, nullptr, &N.kp);
	unsigned char pb[32]; secp256k1_xonly_pubkey_serialize(N.ctx, pb, &xp);
	N.pubHex = hexOf(pb, 32);
	sha256("datools-v1-key|" + g.code, N.key);
	N.myTopic = topicOf(g.myId);
	for (const char *h : NOSTR_RELAYS) { auto r = std::make_unique<NRelay>(); r->host = h; N.relays.push_back(std::move(r)); }
	for (auto &r : N.relays) nostrOpen(r.get());
	logf("[backup] introductions also go through %zu Nostr relays (encrypted with the code)", N.relays.size());
}
static void nostrTick() {   // every 10 s from the main loop: reopen relays that dropped
	for (auto &r : N.relays) if (!r->live && (!r->ws || r->ws->isClosed())) nostrOpen(r.get());
}

static void connectSignal() {
	std::string token = randomToken(10, "abcdefghijklmnopqrstuvwxyz0123456789");
	std::string url = "wss://" + g.signalHost + ":443/peerjs?key=peerjs&id=" + g.myId + "&token=" + token + "&version=1.5.5";
	g.ws = std::make_shared<rtc::WebSocket>();
	g.ws->onOpen([] { logf("[signal] connected to %s", g.signalHost.c_str()); });
	g.ws->onClosed([] { g.registered = false; logf("[signal] connection to %s closed", g.signalHost.c_str()); });
	g.ws->onError([](std::string e) { logf("[signal] error: %s", e.c_str()); });
	g.ws->onMessage([](rtc::message_variant m) { if (std::holds_alternative<std::string>(m)) onMessage(std::get<std::string>(m)); });
	g.ws->open(url);
}

static std::string exeDir() {
	char p[MAX_PATH]; GetModuleFileNameA(nullptr, p, MAX_PATH);
	std::string s(p); auto i = s.find_last_of("\\/"); return i == std::string::npos ? "." : s.substr(0, i);
}

static bool validCode(std::string &c) {
	for (auto &ch : c) ch = (char)toupper((unsigned char)ch);
	if (c.size() != 4) return false;
	for (char ch : c) if (ch < 'A' || ch > 'Z') return false;
	return true;
}

int main(int argc, char **argv) {
	g_dir = exeDir();
	g_log = fopen((g_dir + "\\DABridge.log").c_str(), "a");
	WSADATA wsa; WSAStartup(MAKEWORD(2, 2), &wsa);
	if (argc < 3 || (strcmp(argv[1], "host") && strcmp(argv[1], "join"))) {
		printf("usage: DABridge host <CODE> | join <CODE>  [--game 7777] [--listen 7790] [--parent <pid>]\n");
		return 2;
	}
	g.host = !strcmp(argv[1], "host");
	g.code = argv[2];
	DWORD parent = 0;
	for (int i = 3; i + 1 < argc; i += 2) {
		if (!strcmp(argv[i], "--game")) g.gamePort = (uint16_t)atoi(argv[i + 1]);
		else if (!strcmp(argv[i], "--listen")) g.listenPort = (uint16_t)atoi(argv[i + 1]);
		else if (!strcmp(argv[i], "--parent")) parent = (DWORD)strtoul(argv[i + 1], nullptr, 10);
		else if (!strcmp(argv[i], "--signal")) g.signalHost = argv[i + 1];
		else if (!strcmp(argv[i], "--game-ip")) g.gameIp = argv[i + 1];
		else if (!strcmp(argv[i], "--modver")) g.modVer = argv[i + 1];
	}
	if (!validCode(g.code)) { printf("the code must be 4 letters\n"); return 2; }
	if (g.modVer.empty()) {   // the mod writes its version next to beacon.txt (the helper DLL passes letters only)
		FILE *vf = fopen((g_dir + "\\..\\mod_version.txt").c_str(), "r");
		if (vf) { char b[64] = ""; if (fgets(b, sizeof b, vf)) g.modVer = b; fclose(vf); }
		while (!g.modVer.empty() && (g.modVer.back() == '\n' || g.modVer.back() == '\r' || g.modVer.back() == ' ')) g.modVer.pop_back();
		for (char &ch : g.modVer) if (ch == ' ') ch = '_';
	}
	g_code = g.code;
	g.myId = g.host ? NS + g.code : NS + "j-" + randomToken(12, "abcdefghijklmnopqrstuvwxyz0123456789");
	logf("==== DABridge %s: %s, code %s (game port %d, local listen %d)", VERSION, g.host ? "HOST" : "JOIN", g.code.c_str(), g.gamePort, g.listenPort);

	rtc::InitLogger(rtc::LogLevel::Warning, [](rtc::LogLevel, std::string msg) { logf("[rtc] %s", msg.c_str()); });
	// 24 Dec 10:17 (approved): the default gives up after ~3 s of silence from the other side (PC2 went quiet
	// while loading a dungeon and the link was closed). Allow about 18 s (0.5+1+2+3x5) before giving up.
	{
		rtc::SctpSettings ss;
		ss.minRetransmitTimeout = std::chrono::milliseconds(500);
		ss.maxRetransmitTimeout = std::chrono::milliseconds(3000);
		ss.maxRetransmitAttempts = 8;
		rtc::SetSctpSettings(ss);
		logf("[webrtc] a quiet link is given about 18 s to recover before it is closed");
	}
	g.cfg.iceServers.emplace_back("stun:stun.l.google.com:19302");
	g.cfg.iceServers.emplace_back("stun:stun1.l.google.com:19302");
	g.cfg.iceServers.emplace_back("stun:global.stun.twilio.com:3478");

	if (g.host) {
		uint16_t port = 0;
		for (uint16_t p = 7797; p < 7807; p++) if (udpPortFree(p)) { port = p; break; }
		if (port) {
			g.cfg.enableIceUdpMux = true;
			g.cfg.portRangeBegin = g.cfg.portRangeEnd = port;
			logf("[router] joiners will connect to UDP port %d on this PC", port);
			portMapStart(port);
		} else logf("[router] UDP ports 7797-7806 are all in use - using a random port, no router opening");
	}
	writeStatus();
	if (g.host) { in_addr tmp; findGameIPv4(g.gamePort, tmp); }
	// test switch: a file "backup_only.txt" next to the exe skips PeerJS, to prove the backup on its own
	{ FILE *bo = fopen((g_dir + "\\backup_only.txt").c_str(), "r");
	  if (bo) { fclose(bo); logf("[signal] TEST: backup_only.txt found - not using PeerJS at all"); g.signalHost = ""; }
	  else connectSignal(); }
	nostrStart();
	if (!g.modVer.empty()) logf("[version] this PC runs DATools %s", g.modVer.c_str());

	HANDLE hParent = parent ? OpenProcess(SYNCHRONIZE, FALSE, parent) : nullptr;
	auto lastBeat = std::chrono::steady_clock::now(), lastStats = lastBeat, lastRetry = lastBeat, lastBeacon = lastBeat;
	std::string lastBeaconLine;
	uint64_t pPk = 0, gPk = 0;
	auto lastPing = std::chrono::steady_clock::now(), lastNostr = lastPing;
	logf("[watchdog] a link that is silent for %d s is treated as dead (once the other bridge answers pings)", WATCHDOG_MS / 1000);
	while (true) {
		std::this_thread::sleep_for(250ms);
		auto now = std::chrono::steady_clock::now();
		if (hParent && WaitForSingleObject(hParent, 0) == WAIT_OBJECT_0) { logf("[bridge] the game closed - exiting"); break; }
		if (now - lastBeat >= 5s) { lastBeat = now; wsSend({{"type", "HEARTBEAT"}}); }
		// the hosting side keeps its registration alive: reconnect to the server if it dropped
		if (g.host && !g.signalHost.empty() && (!g.ws || g.ws->isClosed()) && now - lastRetry >= 5s) { lastRetry = now; logf("[signal] reconnecting"); connectSignal(); }
		nostrFlush();
		if (now - lastNostr >= 10s) { lastNostr = now; nostrTick(); }
		{   // 24 Dec 22:21: PeerJS down - start the join through the backup alone after 6 s
			bool have; { std::lock_guard<std::mutex> lk(g.mx); have = (bool)g.joinTunnel; }
			if (!g.host && !have && !g.noRetry && !g.registered && nostrUp() && now - g.startedAt >= 6s) {
				logf("[signal] PeerJS isn't answering - dialling through the backup only");
				startJoin();
			}
			// no answer at all for 15 s (host not there yet, or the offer was lost): dial again
			if (!g.host && have && !g.joinAnswered && !g.retryJoin && !g.noRetry && now - g.joinStartedAt >= 15s) {
				setState("waiting", "no game hosted with code " + g.code + " yet - trying again");
				g.retryJoin = true;
			}
		}
		if (!g.host && g.retryJoin && !g.noRetry && (g.registered || nostrUp()) && now - lastRetry >= 5s) {
			lastRetry = now; g.retryJoin = false;
			std::shared_ptr<Tunnel> old;
			{ std::lock_guard<std::mutex> lk(g.mx); old = g.joinTunnel; g.joinTunnel.reset(); g.tunnels.clear(); }
			bool wasOpen = old && old->dc && old->dc->isOpen();
			closeTunnel(old);
			(void)wasOpen;
			logf("[tunnel] dialling the host again");
			startJoin();
		}
		if (g.host && now - lastBeacon >= 2s) {
			lastBeacon = now;
			std::string line;
			FILE *bf = fopen((g_dir + "\\..\\beacon.txt").c_str(), "r");
			if (bf) { char b[256] = ""; if (fgets(b, sizeof b, bf)) line = b; fclose(bf); }
			while (!line.empty() && (line.back() == '\n' || line.back() == '\r')) line.pop_back();
			if (line.rfind("DATOOLS1|", 0) == 0) {
				std::vector<std::shared_ptr<rtc::DataChannel>> ctls;
				{ std::lock_guard<std::mutex> lk(g.mx); for (auto &kv : g.tunnels) { auto c = std::atomic_load(&kv.second->ctl); if (c && c->isOpen()) ctls.push_back(c); } }
				for (auto &c : ctls) { try { c->send("BEACON " + line); } catch (...) {} }
				if (line != lastBeaconLine && !ctls.empty()) { lastBeaconLine = line; logf("[ctl] telling %zu joiner(s) the camp is online", ctls.size()); }
			} else lastBeaconLine.clear();
		}
		if (g.host) {   // drop tunnels whose joiner has gone
			std::vector<std::shared_ptr<Tunnel>> dead;
			{
				std::lock_guard<std::mutex> lk(g.mx);
				for (auto it = g.tunnels.begin(); it != g.tunnels.end();) {
					auto st = it->second->pc->state();
					if (st == rtc::PeerConnection::State::Failed || st == rtc::PeerConnection::State::Closed) { dead.push_back(it->second); it = g.tunnels.erase(it); }
					else ++it;
				}
			}
			for (auto &t : dead) parkTunnel(t);
			expireParked();
		}
		if (!g.host && !g.signalHost.empty() && (!g.ws || g.ws->isClosed()) && now - lastRetry >= 5s) { lastRetry = now; logf("[signal] reconnecting"); connectSignal(); }
		if (now - lastPing >= 1s) {   // 24 Dec 13:06: link watchdog (see Tunnel)
			lastPing = now;
			std::vector<std::shared_ptr<Tunnel>> ts;
			{ std::lock_guard<std::mutex> lk(g.mx); for (auto &kv : g.tunnels) ts.push_back(kv.second); }
			long long nm = nowMs();
			for (auto &t : ts) {
				auto c = std::atomic_load(&t->ctl);
				if (!c || !c->isOpen()) continue;
				try { c->send(std::string("PING")); } catch (...) {}
				if (t->lastHeardMs == 0) t->lastHeardMs = nm;
				if (t->peerPings && !t->watchdogFired && nm - t->lastHeardMs > WATCHDOG_MS) {
					t->watchdogFired = true;
					logf("[watchdog] heard nothing from %s for %lld s - treating the link as dead", t->peerId.c_str(), (nm - t->lastHeardMs) / 1000);
					if (g.host) { try { t->pc->close(); } catch (...) {} }
					else { setState("waiting", "lost the link to the host - dialling again"); g.retryJoin = true; }
				}
			}
		}
		{   // live count of open channels for the status file
			int open = 0;
			{ std::lock_guard<std::mutex> lk(g.mx); for (auto &kv : g.tunnels) if (kv.second->dc && kv.second->dc->isOpen()) open++; }
			if (open != g_peers.load()) { g_peers = open; writeStatus(); }
		}
		if (now - lastStats >= 10s) {
			lastStats = now;
			uint64_t tp = g_stats.toPeerPk, tg = g_stats.toGamePk;
			if (tp != pPk || tg != gPk || g_stats.dropped || g_stats.oversize)
				logf("[stats] to peer %llu pk (%llu KB), to game %llu pk (%llu KB), last 10 s %llu/%llu pk, largest %zu B, dropped %llu, oversize %llu, peers %d",
				     (unsigned long long)tp, (unsigned long long)(g_stats.toPeerB / 1024), (unsigned long long)tg, (unsigned long long)(g_stats.toGameB / 1024),
				     (unsigned long long)(tp - pPk), (unsigned long long)(tg - gPk), g_stats.maxPk.load(),
				     (unsigned long long)g_stats.dropped.load(), (unsigned long long)g_stats.oversize.load(), g_peers.load());
			pPk = tp; gPk = tg;
		}
	}
	portMapStop();
	setState("stopped");
	return 0;
}
