/* haulmp-discord - passes Discord status messages from Proton to Linux.
 *
 * Offers the pipe that Windows programs use to find Discord and forwards the
 * bytes to relay.py over 127.0.0.1. It installs nothing, writes no files and
 * does not look at or touch any other program. Build with build.sh. MIT. */
#define API __declspec(dllimport) __stdcall
typedef void *HANDLE;
typedef unsigned int DWORD;
typedef unsigned long long SOCKET;
typedef struct { unsigned long long internal, high, offset; HANDLE event; } OVERLAPPED;
typedef struct { unsigned short family, port; unsigned int addr; char zero[8]; } ADDR;
typedef DWORD(__stdcall *THREAD)(void *);

HANDLE API CreateNamedPipeA(const char *, DWORD, DWORD, DWORD, DWORD, DWORD, DWORD, void *);
int API ConnectNamedPipe(HANDLE, OVERLAPPED *);
int API DisconnectNamedPipe(HANDLE);
int API ReadFile(HANDLE, void *, DWORD, DWORD *, OVERLAPPED *);
int API WriteFile(HANDLE, const void *, DWORD, DWORD *, OVERLAPPED *);
int API GetOverlappedResult(HANDLE, OVERLAPPED *, DWORD *, int);
int API CancelIoEx(HANDLE, OVERLAPPED *);
HANDLE API CreateEventA(void *, int, int, const char *);
HANDLE API CreateThread(void *, unsigned long long, THREAD, void *, DWORD, DWORD *);
DWORD API WaitForSingleObject(HANDLE, DWORD);
DWORD API GetEnvironmentVariableA(const char *, char *, DWORD);
DWORD API GetLastError(void);
int API CloseHandle(HANDLE);
void API ExitProcess(DWORD);
int API WSAStartup(unsigned short, void *);
SOCKET API socket(int, int, int);
int API connect(SOCKET, const ADDR *, int);
int API send(SOCKET, const char *, int, int);
int API recv(SOCKET, char *, int, int);
int API shutdown(SOCKET, int);
int API closesocket(SOCKET);

#define INVALID ((HANDLE)-1)
#define IO_PENDING 997
#define FOREVER 0xffffffffu
#define CHUNK 2048
#define NOSOCK (~0ull)

static unsigned short port;      /* network byte order */
static char token[32];           /* from relay.py */

typedef struct { HANDLE pipe; SOCKET sock; } LINK;

/* Finish a pipe operation; returns bytes moved, 0 on any failure. */
static DWORD finish(HANDLE pipe, int ok, OVERLAPPED *o)
{
	DWORD n = 0;
	if (!ok && GetLastError() != IO_PENDING)
		return 0;
	return GetOverlappedResult(pipe, o, &n, 1) ? n : 0;
}

static int send_all(SOCKET s, const char *p, int n)
{
	while (n > 0) {
		int sent = send(s, p, n, 0);
		if (sent <= 0)
			return 0;
		p += sent;
		n -= sent;
	}
	return 1;
}

static DWORD __stdcall discord_to_game(void *arg)
{
	LINK *l = arg;
	char buf[CHUNK];
	int n;
	OVERLAPPED o = {0};
	o.event = CreateEventA(0, 1, 0, 0);
	while ((n = recv(l->sock, buf, CHUNK, 0)) > 0) {
		int done = 0;
		while (done < n) {
			DWORD w = finish(l->pipe, WriteFile(l->pipe, buf + done, n - done, 0, &o), &o);
			if (!w)
				goto out;
			done += w;
		}
	}
out:
	CloseHandle(o.event);
	CancelIoEx(l->pipe, 0);      /* wakes game_to_discord */
	DisconnectNamedPipe(l->pipe);
	return 0;
}

static void game_to_discord(LINK *l)
{
	char buf[CHUNK];
	DWORD n;
	OVERLAPPED o = {0};
	o.event = CreateEventA(0, 1, 0, 0);
	while ((n = finish(l->pipe, ReadFile(l->pipe, buf, CHUNK, 0, &o), &o)) > 0)
		if (!send_all(l->sock, buf, n))
			break;
	CloseHandle(o.event);
}

static SOCKET relay(char role)
{
	ADDR a = {2, port, 0x0100007f, {0}};      /* 127.0.0.1 */
	SOCKET s = socket(2, 1, 0);
	if (connect(s, &a, sizeof a) == 0 && send_all(s, token, 32) && send_all(s, &role, 1))
		return s;
	closesocket(s);
	return NOSOCK;
}

static DWORD __stdcall serve(void *arg)
{
	LINK l = {arg, relay('G')};
	if (l.sock != NOSOCK) {
		HANDLE t = CreateThread(0, 0, discord_to_game, &l, 0, 0);
		if (t) {
			game_to_discord(&l);
			shutdown(l.sock, 2);      /* wakes discord_to_game */
			WaitForSingleObject(t, FOREVER);
			CloseHandle(t);
		}
		closesocket(l.sock);
	}
	DisconnectNamedPipe(l.pipe);
	CloseHandle(l.pipe);
	return 0;
}

/* HAULMP_DISCORD is "port:token". */
static int settings(void)
{
	char v[64];
	DWORD n = GetEnvironmentVariableA("HAULMP_DISCORD", v, sizeof v), i = 0, p = 0;
	if (n < 34 || n >= sizeof v)
		return 0;
	for (; i < n && v[i] >= '0' && v[i] <= '9' && p < 65536; i++)
		p = p * 10 + (v[i] - '0');
	if (!p || p > 65535 || v[i] != ':' || n - i - 1 != 32)
		return 0;
	port = (unsigned short)(p << 8 | p >> 8);
	for (DWORD k = 0; k < 32; k++)
		token[k] = v[i + 1 + k];
	return 1;
}

/* relay.py closes this connection when the game is over. Proton waits for every
 * program to end before it calls the game closed, so leave right away. */
static DWORD __stdcall leave_with_relay(void *arg)
{
	char c;
	while (recv((SOCKET)arg, &c, 1, 0) > 0)
		;
	ExitProcess(0);
	return 0;
}

void start(void)
{
	static char wsa[1024];
	OVERLAPPED o = {0};
	SOCKET control;
	if (!settings() || WSAStartup(0x0202, wsa) || (control = relay('C')) == NOSOCK ||
	    !CreateThread(0, 0, leave_with_relay, (void *)control, 0, 0))
		ExitProcess(1);
	o.event = CreateEventA(0, 1, 0, 0);
	for (DWORD first = 0x00080000;; first = 0) {      /* first: fail if the pipe exists */
		HANDLE t, pipe = CreateNamedPipeA("\\\\.\\pipe\\discord-ipc-0",
			0x40000003 | first, 8 /* bytes, local only */, 255, 65536, 65536, 0, 0);
		if (pipe == INVALID)
			ExitProcess(2);
		if (!ConnectNamedPipe(pipe, &o) && GetLastError() == IO_PENDING) {
			DWORD n;
			GetOverlappedResult(pipe, &o, &n, 1);
		}
		t = CreateThread(0, 0, serve, pipe, 0, 0);
		if (t)
			CloseHandle(t);
		else
			CloseHandle(pipe);
	}
}
