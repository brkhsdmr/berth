#define NOMINMAX
#include <winsock2.h>
#include <ws2tcpip.h>
#include <bcrypt.h>
#include <shlobj.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include "share.h"
#include "source.h"
#include "../core/x25519.h"

#pragma comment(lib, "ws2_32")
#pragma comment(lib, "bcrypt")

namespace {
using Bytes = std::vector<uint8_t>;

// MARK: Şifreleme yardımcıları (BCrypt)

Bytes hmac(const Bytes& key, const Bytes& data) {
    Bytes out(32);
    BCRYPT_ALG_HANDLE alg = nullptr;
    BCRYPT_HASH_HANDLE hash = nullptr;
    if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_SHA256_ALGORITHM, nullptr, BCRYPT_ALG_HANDLE_HMAC_FLAG) == 0) {
        if (BCryptCreateHash(alg, &hash, nullptr, 0, const_cast<PUCHAR>(key.data()), ULONG(key.size()), 0) == 0) {
            BCryptHashData(hash, const_cast<PUCHAR>(data.data()), ULONG(data.size()), 0);
            BCryptFinishHash(hash, out.data(), ULONG(out.size()), 0);
            BCryptDestroyHash(hash);
        }
        BCryptCloseAlgorithmProvider(alg, 0);
    }
    return out;
}

/// RFC 5869: önce özütleme, sonra 64 bayta açma.
Bytes hkdf(const Bytes& salt, const Bytes& ikm, const Bytes& info, size_t length) {
    Bytes prk = hmac(salt, ikm), okm, previous;
    for (uint8_t counter = 1; okm.size() < length; ++counter) {
        Bytes input = previous;
        input.insert(input.end(), info.begin(), info.end());
        input.push_back(counter);
        previous = hmac(prk, input);
        okm.insert(okm.end(), previous.begin(), previous.end());
    }
    okm.resize(length);
    return okm;
}

/// AES-GCM sağlayıcısı süreç boyunca bir kez açılır (her iletide açmak, saniyede yüz hareketin
/// her birine gereksiz iş ve titreşim katıyordu).
BCRYPT_ALG_HANDLE aesProvider() {
    static BCRYPT_ALG_HANDLE alg = [] {
        BCRYPT_ALG_HANDLE h = nullptr;
        if (BCryptOpenAlgorithmProvider(&h, BCRYPT_AES_ALGORITHM, nullptr, 0) != 0) return BCRYPT_ALG_HANDLE(nullptr);
        BCryptSetProperty(h, BCRYPT_CHAINING_MODE, PUCHAR(BCRYPT_CHAIN_MODE_GCM), sizeof(BCRYPT_CHAIN_MODE_GCM), 0);
        return h;
    }();
    return alg;
}
}

GcmKey::~GcmKey() { reset(); }

void GcmKey::reset() {
    if (handle_) BCryptDestroyKey(BCRYPT_KEY_HANDLE(handle_));
    handle_ = nullptr;
}

bool GcmKey::set(const std::vector<uint8_t>& key) {
    reset();
    BCRYPT_KEY_HANDLE h = nullptr;
    if (!aesProvider() || BCryptGenerateSymmetricKey(aesProvider(), &h, nullptr, 0, const_cast<PUCHAR>(key.data()), ULONG(key.size()), 0) != 0) return false;
    handle_ = h;
    return true;
}

namespace {
/// AES-256-GCM; nonce 4 sıfır bayt + 8 bayt büyük sonlu sayaç. Mühürlerken etiket sona eklenir,
/// açarken sondaki 16 bayt etikettir. Açılamazsa boş döner ve `ok` false olur.
Bytes gcm(const GcmKey& key, uint64_t counter, const Bytes& input, bool encrypt, bool& ok) {
    ok = false;
    Bytes out;
    if (!key.valid() || (!encrypt && input.size() < 16)) return out;
    uint8_t nonce[12] = {};
    for (int i = 0; i < 8; ++i) nonce[4 + i] = uint8_t(counter >> (56 - 8 * i));
    BCRYPT_KEY_HANDLE handle = BCRYPT_KEY_HANDLE(key.handle());
    {
        uint8_t tag[16] = {};
        size_t bodySize = encrypt ? input.size() : input.size() - 16;
        if (!encrypt) std::memcpy(tag, input.data() + bodySize, 16);
        BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO info;
        BCRYPT_INIT_AUTH_MODE_INFO(info);
        info.pbNonce = nonce;
        info.cbNonce = sizeof nonce;
        info.pbTag = tag;
        info.cbTag = sizeof tag;
        out.resize(bodySize);
        ULONG written = 0;
        NTSTATUS status = encrypt
            ? BCryptEncrypt(handle, const_cast<PUCHAR>(input.data()), ULONG(bodySize), &info, nullptr, 0, out.data(), ULONG(out.size()), &written, 0)
            : BCryptDecrypt(handle, const_cast<PUCHAR>(input.data()), ULONG(bodySize), &info, nullptr, 0, out.data(), ULONG(out.size()), &written, 0);
        if (status == 0) {
            ok = true;
            if (encrypt) out.insert(out.end(), tag, tag + 16);
        } else {
            out.clear();
        }
    }
    return out;
}

const char* kBase64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

std::string base64(const Bytes& data) {
    std::string out;
    for (size_t i = 0; i < data.size(); i += 3) {
        uint32_t v = uint32_t(data[i]) << 16;
        if (i + 1 < data.size()) v |= uint32_t(data[i + 1]) << 8;
        if (i + 2 < data.size()) v |= data[i + 2];
        out += kBase64[(v >> 18) & 63];
        out += kBase64[(v >> 12) & 63];
        out += i + 1 < data.size() ? kBase64[(v >> 6) & 63] : '=';
        out += i + 2 < data.size() ? kBase64[v & 63] : '=';
    }
    return out;
}

Bytes unbase64(const std::string& text) {
    Bytes out;
    uint32_t v = 0;
    int bits = 0;
    for (char c : text) {
        const char* at = std::strchr(kBase64, c);
        if (c == '=' || !at || !c) continue;
        v = (v << 6) | uint32_t(at - kBase64);
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            out.push_back(uint8_t(v >> bits));
        }
    }
    return out;
}

Bytes hex(const char* s) {
    Bytes v;
    for (size_t i = 0; s[i] && s[i + 1]; i += 2) v.push_back(uint8_t(std::stoi(std::string(s + i, 2), nullptr, 16)));
    return v;
}

int16_t i16(const Bytes& b, size_t at) { return int16_t(uint16_t(b[at]) | uint16_t(b[at + 1]) << 8); }

float f32(const Bytes& b, size_t at) {
    uint32_t bits = uint32_t(b[at]) | uint32_t(b[at + 1]) << 8 | uint32_t(b[at + 2]) << 16 | uint32_t(b[at + 3]) << 24;
    float f;
    std::memcpy(&f, &bits, 4);
    return f;
}

void putF32(Bytes& b, float f) {
    uint32_t bits;
    std::memcpy(&bits, &f, 4);
    for (int i = 0; i < 4; ++i) b.push_back(uint8_t(bits >> (8 * i)));
}

bool recvAll(SOCKET s, Bytes& buffer, size_t need, std::atomic<bool>& running, int& silent) {
    while (buffer.size() < need && running) {
        char chunk[4096];
        int n = recv(s, chunk, sizeof chunk, 0);
        if (n == 0) return false;
        if (n < 0) {
            if (WSAGetLastError() == WSAETIMEDOUT && ++silent <= 2) return true; // Çağıran yoklar.
            return false;
        }
        silent = 0;
        buffer.insert(buffer.end(), chunk, chunk + n);
    }
    return running.load();
}

RECT virtualScreen() {
    int x = GetSystemMetrics(SM_XVIRTUALSCREEN), y = GetSystemMetrics(SM_YVIRTUALSCREEN);
    return {x, y, x + GetSystemMetrics(SM_CXVIRTUALSCREEN), y + GetSystemMetrics(SM_CYVIRTUALSCREEN)};
}

void moveTo(int x, int y) {
    RECT v = virtualScreen();
    INPUT in{};
    in.type = INPUT_MOUSE;
    in.mi.dx = MulDiv(x - v.left, 65535, std::max(1L, v.right - v.left - 1));
    in.mi.dy = MulDiv(y - v.top, 65535, std::max(1L, v.bottom - v.top - 1));
    in.mi.dwFlags = MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK;
    SendInput(1, &in, sizeof in);
}

void button(int which, bool down) {
    INPUT in{};
    in.type = INPUT_MOUSE;
    switch (which) {
    case 0: in.mi.dwFlags = down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP; break;
    case 1: in.mi.dwFlags = down ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP; break;
    case 2: in.mi.dwFlags = down ? MOUSEEVENTF_MIDDLEDOWN : MOUSEEVENTF_MIDDLEUP; break;
    default:
        in.mi.dwFlags = down ? MOUSEEVENTF_XDOWN : MOUSEEVENTF_XUP;
        in.mi.mouseData = which == 3 ? XBUTTON1 : XBUTTON2;
    }
    SendInput(1, &in, sizeof in);
}

void key(uint16_t scan, bool extended, bool down) {
    INPUT in{};
    in.type = INPUT_KEYBOARD;
    in.ki.wScan = scan;
    in.ki.dwFlags = KEYEVENTF_SCANCODE | (extended ? KEYEVENTF_EXTENDEDKEY : 0) | (down ? 0 : KEYEVENTF_KEYUP);
    SendInput(1, &in, sizeof in);
}

constexpr UINT kClipboardStop = WM_APP + 1;

bool fileOnClipboard() {
    static const UINT descriptor = RegisterClipboardFormatW(CFSTR_FILEDESCRIPTORW);
    return IsClipboardFormatAvailable(CF_HDROP) || (descriptor && IsClipboardFormatAvailable(descriptor));
}

std::wstring currentClipboardText(HWND owner) {
    std::wstring text;
    for (int attempt = 0; attempt < 5; ++attempt) {
        if (OpenClipboard(owner)) {
            if (HANDLE data = GetClipboardData(CF_UNICODETEXT)) {
                if (auto* chars = static_cast<const wchar_t*>(GlobalLock(data))) {
                    text = chars;
                    GlobalUnlock(data);
                }
            }
            CloseClipboard();
            break;
        }
        Sleep(10);
    }
    return text;
}
}

// MARK: Bağlantı

InputShareLink::~InputShareLink() { stop(); }

void InputShareLink::configure(const std::wstring& host, const std::wstring& token) {
    if (host == host_ && token == token_ && (running_ || host.empty())) return;
    stop();
    host_ = host;
    token_ = token;
    if (host.empty() || token.empty()) {
        setStatus(tx(L"Kapalı", L"Off"));
        return;
    }
    running_ = true;
    thread_ = std::thread(&InputShareLink::run, this, host, toUtf8(token));
    clipboardThread_ = std::thread(&InputShareLink::clipboardLoop, this);
}

void InputShareLink::stop() {
    running_ = false;
    unsigned long long s = socket_.exchange(~0ull);
    if (s != ~0ull) closesocket(SOCKET(s));
    if (HWND w = clipboardWindow_.load()) PostMessageW(w, kClipboardStop, 0, 0);
    if (thread_.joinable()) thread_.join();
    if (clipboardThread_.joinable()) clipboardThread_.join();
}

std::wstring InputShareLink::status() const {
    std::lock_guard<std::mutex> guard(lock_);
    return status_;
}

void InputShareLink::setStatus(const std::wstring& s) {
    std::lock_guard<std::mutex> guard(lock_);
    status_ = s;
}

bool InputShareLink::sendMessage(const Bytes& plain) {
    std::lock_guard<std::mutex> guard(sendLock_);
    unsigned long long s = socket_.load();
    if (s == ~0ull || !sendKey_.valid()) return false;
    bool ok = false;
    Bytes body = gcm(sendKey_, sendCounter_, plain, true, ok);
    if (!ok) return false;
    ++sendCounter_;
    Bytes frame = {uint8_t(body.size() >> 24), uint8_t(body.size() >> 16), uint8_t(body.size() >> 8), uint8_t(body.size())};
    frame.insert(frame.end(), body.begin(), body.end());
    return send(SOCKET(s), reinterpret_cast<const char*>(frame.data()), int(frame.size()), 0) == int(frame.size());
}

void InputShareLink::run(std::wstring host, std::string token) {
    WSADATA wsa;
    WSAStartup(MAKEWORD(2, 2), &wsa);
    wchar_t computer[MAX_COMPUTERNAME_LENGTH + 1] = L"Windows";
    DWORD length = MAX_COMPUTERNAME_LENGTH + 1;
    GetComputerNameW(computer, &length);
    bool denied = false, blocked = false;

    while (running_) {
        setStatus(tx(L"Bağlanıyor…", L"Connecting…"));
        addrinfoW hints{};
        hints.ai_socktype = SOCK_STREAM;
        hints.ai_protocol = IPPROTO_TCP;
        addrinfoW* found = nullptr;
        SOCKET s = INVALID_SOCKET;
        if (GetAddrInfoW(host.c_str(), L"47654", &hints, &found) == 0) {
            for (auto* a = found; a && s == INVALID_SOCKET; a = a->ai_next) {
                SOCKET candidate = socket(a->ai_family, a->ai_socktype, a->ai_protocol);
                if (candidate == INVALID_SOCKET) continue;
                socket_ = candidate;
                if (connect(candidate, a->ai_addr, int(a->ai_addrlen)) == 0) s = candidate;
                else if (socket_.exchange(~0ull) != ~0ull) closesocket(candidate);
            }
            FreeAddrInfoW(found);
        }
        if (s == INVALID_SOCKET) {
            setStatus(tx(L"Mac'e ulaşılamıyor; yeniden denenecek.", L"Can't reach the Mac; will retry."));
        } else {
            BOOL on = TRUE;
            setsockopt(s, SOL_SOCKET, SO_KEEPALIVE, reinterpret_cast<const char*>(&on), sizeof on);
            setsockopt(s, IPPROTO_TCP, TCP_NODELAY, reinterpret_cast<const char*>(&on), sizeof on);
            DWORD timeout = 25000;
            setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&timeout), sizeof timeout);

            // El sıkışma: açık anahtarlar düz metin satırlarıyla değişir.
            Bytes secret(32), own(32);
            BCryptGenRandom(nullptr, secret.data(), ULONG(secret.size()), BCRYPT_USE_SYSTEM_PREFERRED_RNG);
            x25519::publicKey(own.data(), secret.data());
            std::string line = "SHARE1 " + base64(own) + "\n";
            send(s, line.c_str(), int(line.size()), 0);

            Bytes buffer;
            int silent = 0;
            bool handshake = false;
            while (running_ && !handshake) {
                auto newline = std::find(buffer.begin(), buffer.end(), uint8_t('\n'));
                if (newline != buffer.end()) {
                    std::string reply(buffer.begin(), newline);
                    buffer.erase(buffer.begin(), newline + 1);
                    if (reply.rfind("SHARE1 ", 0) != 0) break;
                    Bytes peer = unbase64(reply.substr(7));
                    if (peer.size() != 32) break;
                    Bytes shared(32);
                    x25519::scalarmult(shared.data(), secret.data(), peer.data());
                    Bytes info = {'b', 'e', 'r', 't', 'h', '-', 's', 'h', 'a', 'r', 'e', '-', '1'};
                    info.insert(info.end(), own.begin(), own.end());
                    info.insert(info.end(), peer.begin(), peer.end());
                    Bytes keys = hkdf(Bytes(token.begin(), token.end()), shared, info, 64);
                    {
                        std::lock_guard<std::mutex> guard(sendLock_);
                        receiveKey_.set(Bytes(keys.begin(), keys.begin() + 32)); // Mac → Windows
                        sendKey_.set(Bytes(keys.begin() + 32, keys.end()));      // Windows → Mac
                        sendCounter_ = receiveCounter_ = 0;
                    }
                    handshake = true;
                    break;
                }
                if (!recvAll(s, buffer, buffer.size() + 1, running_, silent) || silent > 0) break;
            }
            std::fill(secret.begin(), secret.end(), uint8_t(0));

            if (handshake) {
                std::string name = toUtf8(computer);
                Bytes hello = {'H'};
                hello.insert(hello.end(), name.begin(), name.end());
                sendMessage(hello);
                bool accepted = false;
                while (running_) {
                    if (buffer.size() >= 4) {
                        size_t length = size_t(buffer[0]) << 24 | size_t(buffer[1]) << 16 | size_t(buffer[2]) << 8 | buffer[3];
                        if (length > 4 * 1024 * 1024) break;
                        if (buffer.size() >= 4 + length) {
                            Bytes body(buffer.begin() + 4, buffer.begin() + 4 + length);
                            buffer.erase(buffer.begin(), buffer.begin() + 4 + length);
                            bool ok = false;
                            Bytes plain = gcm(receiveKey_, receiveCounter_, body, false, ok);
                            if (!ok || plain.empty()) break;
                            ++receiveCounter_;
                            if (plain[0] == 'O') {
                                accepted = true;
                                denied = blocked = false;
                                ready_ = true;
                                setStatus(tx(L"Bağlı: ", L"Connected: ") + host);
                            } else if (plain[0] == 'Z') {
                                blocked = true;
                                setStatus(tx(L"Mac bu bilgisayarın bağlantısını kesti; Mac'teki Berth ayarlarından izin verin.",
                                             L"The Mac disconnected this PC; allow it again in Berth's settings on the Mac."));
                            } else if (accepted) {
                                handle(plain);
                            }
                            continue;
                        }
                    }
                    size_t before = buffer.size();
                    if (!recvAll(s, buffer, before + 1, running_, silent)) break;
                    if (silent > 0 && buffer.size() == before) sendMessage({'P'}); // Sessizlik: canlı mı?
                }
                if (!accepted && !blocked && running_) {
                    denied = true;
                    setStatus(tx(L"Kod kabul edilmedi; Mac'teki kodu girin.", L"Code rejected; enter the code shown on the Mac."));
                }
            }
            ready_ = false;
            releaseAll();
            active_ = false;
            {
                std::lock_guard<std::mutex> guard(sendLock_);
                if (socket_.exchange(~0ull) != ~0ull) closesocket(s);
                sendKey_.reset();
                receiveKey_.reset();
            }
            if (running_ && !denied && !blocked) setStatus(tx(L"Bağlantı koptu; yeniden denenecek.", L"Connection lost; will retry."));
        }
        int wait = blocked ? 300 : denied ? 100 : 30;
        for (int i = 0; i < wait && running_; ++i) Sleep(100);
    }
    WSACleanup();
}

// MARK: Gelen iletiler

void InputShareLink::handle(const Bytes& m) {
    switch (m[0]) {
    case 'E':
        if (m.size() >= 6) {
            // Kenar: 0 sol, 1 sağ, 2 üst, 3 alt; 0xFF ise imleç olduğu yerde kalır.
            RECT v = virtualScreen();
            double t = std::clamp(double(f32(m, 2)), 0.0, 1.0);
            int x = v.left + int(std::lround(t * (v.right - v.left - 1)));
            int y = v.top + int(std::lround(t * (v.bottom - v.top - 1)));
            switch (m[1]) {
            case 0: moveTo(v.left + 2, y); break;
            case 1: moveTo(v.right - 3, y); break;
            case 2: moveTo(x, v.top + 2); break;
            case 3: moveTo(x, v.bottom - 3); break;
            default: break;
            }
            active_ = true;
            push_ = 0;
            pushEdge_ = -1;
        }
        break;
    case 'L':
        releaseAll();
        active_ = false;
        break;
    case 'M':
        if (m.size() >= 5 && active_) moveBy(i16(m, 1), i16(m, 3));
        break;
    case 'B':
        if (m.size() >= 3 && active_) {
            bool down = m[2] != 0;
            if (down) pressedButtons_.insert(m[1]); else pressedButtons_.erase(m[1]);
            button(m[1], down);
        }
        break;
    case 'W':
        if (m.size() >= 5 && active_) {
            int dy = i16(m, 1), dx = i16(m, 3);
            INPUT in{};
            in.type = INPUT_MOUSE;
            if (dy) {
                in.mi.dwFlags = MOUSEEVENTF_WHEEL;
                in.mi.mouseData = DWORD(dy);
                SendInput(1, &in, sizeof in);
            }
            if (dx) {
                in.mi.dwFlags = MOUSEEVENTF_HWHEEL;
                in.mi.mouseData = DWORD(dx);
                SendInput(1, &in, sizeof in);
            }
        }
        break;
    case 'K':
        if (m.size() >= 4 && active_) {
            uint16_t scan = uint16_t(m[1]) | uint16_t(m[2]) << 8;
            bool extended = m[3] & 1, down = (m[3] & 2) == 0;
            uint32_t id = scan | (extended ? 0x10000u : 0u);
            if (down) pressedKeys_.insert(id); else pressedKeys_.erase(id);
            key(scan, extended, down);
        }
        break;
    case 'C': {
        std::wstring text = fromUtf8(std::string(m.begin() + 1, m.end()));
        HWND owner = clipboardWindow_.load();
        // Panoda dosya varsa (ör. RDP ile kopyalanmış) ya da metin zaten aynıysa dokunulmaz: üzerine
        // yazmak dosya kaydını ve biçimli metni siler.
        if (fileOnClipboard() || currentClipboardText(owner) == text) {
            std::lock_guard<std::mutex> guard(lock_);
            lastReceived_ = text;
            break;
        }
        {
            std::lock_guard<std::mutex> guard(lock_);
            lastReceived_ = text;
        }
        for (int attempt = 0; attempt < 10; ++attempt) {
            if (OpenClipboard(owner)) {
                EmptyClipboard();
                size_t bytes = (text.size() + 1) * sizeof(wchar_t);
                if (HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, bytes)) {
                    std::memcpy(GlobalLock(memory), text.c_str(), bytes);
                    GlobalUnlock(memory);
                    if (!SetClipboardData(CF_UNICODETEXT, memory)) GlobalFree(memory);
                }
                CloseClipboard();
                break;
            }
            Sleep(20);
        }
        break;
    }
    default:
        break;
    }
}

/// Shift basılıyken imleç bir kenara dayanıp o yöne 30 piksel daha itilince Mac'e bildirilir.
/// Denetim `leave` gelene kadar burada kalır (Mac o kenarı bir yere bağlamadıysa hiçbir şey olmaz).
void InputShareLink::moveBy(int dx, int dy) {
    POINT p;
    GetCursorPos(&p);
    RECT v = virtualScreen();
    bool shift = pressedKeys_.count(0x2A) || pressedKeys_.count(0x36);
    int edge = -1, outward = 0;
    if (p.x <= v.left && dx < 0) { edge = 0; outward = -dx; }
    else if (p.x >= v.right - 1 && dx > 0) { edge = 1; outward = dx; }
    else if (p.y <= v.top && dy < 0) { edge = 2; outward = -dy; }
    else if (p.y >= v.bottom - 1 && dy > 0) { edge = 3; outward = dy; }
    if (shift && edge >= 0) {
        if (edge != pushEdge_) { pushEdge_ = edge; push_ = 0; }
        push_ += outward;
        ULONGLONG now = GetTickCount64();
        if (push_ >= 30 && now - lastExit_ > 600) {
            lastExit_ = now;
            push_ = 0;
            Bytes exit = {'X', uint8_t(edge)};
            double along = edge <= 1 ? double(p.y - v.top) / std::max(1L, v.bottom - v.top - 1)
                                     : double(p.x - v.left) / std::max(1L, v.right - v.left - 1);
            putF32(exit, float(along));
            sendMessage(exit);
        }
    } else {
        push_ = 0;
        pushEdge_ = -1;
    }
    int x = std::clamp(int(p.x) + dx, int(v.left), int(v.right) - 1);
    int y = std::clamp(int(p.y) + dy, int(v.top), int(v.bottom) - 1);
    moveTo(x, y);
}

void InputShareLink::releaseAll() {
    for (uint32_t id : pressedKeys_) key(uint16_t(id & 0xFFFF), (id & 0x10000) != 0, false);
    pressedKeys_.clear();
    for (int b : pressedButtons_) button(b, false);
    pressedButtons_.clear();
}

// MARK: Pano

void InputShareLink::clipboardLoop() {
    WNDCLASSW wc{};
    wc.lpfnWndProc = [](HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) -> LRESULT {
        auto* self = reinterpret_cast<InputShareLink*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
        if (msg == WM_CLIPBOARDUPDATE && self) self->sendClipboard();
        if (msg == kClipboardStop) DestroyWindow(hwnd);
        if (msg == WM_DESTROY) PostQuitMessage(0);
        return DefWindowProcW(hwnd, msg, wp, lp);
    };
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"BerthShareClipboard";
    RegisterClassW(&wc);
    HWND window = CreateWindowExW(0, wc.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, wc.hInstance, nullptr);
    if (!window) return;
    SetWindowLongPtrW(window, GWLP_USERDATA, LONG_PTR(this));
    AddClipboardFormatListener(window);
    clipboardWindow_ = window;
    if (!running_) PostMessageW(window, kClipboardStop, 0, 0);
    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) DispatchMessageW(&msg);
    clipboardWindow_ = nullptr;
}

void InputShareLink::sendClipboard() {
    if (!ready_ || fileOnClipboard()) return; // Dosya kopyalandıysa adını metin olarak gönderme.
    std::wstring text;
    for (int attempt = 0; attempt < 10; ++attempt) {
        if (OpenClipboard(clipboardWindow_.load())) {
            if (HANDLE data = GetClipboardData(CF_UNICODETEXT)) {
                if (auto* chars = static_cast<const wchar_t*>(GlobalLock(data))) {
                    text = chars;
                    GlobalUnlock(data);
                }
            }
            CloseClipboard();
            break;
        }
        Sleep(20);
    }
    if (text.empty()) return;
    {
        std::lock_guard<std::mutex> guard(lock_);
        if (text == lastReceived_) return; // Mac'ten gelenin yankısı.
        lastReceived_.clear();
    }
    std::string utf8 = toUtf8(text);
    if (utf8.size() > 1000000) return;
    Bytes message = {'C'};
    message.insert(message.end(), utf8.begin(), utf8.end());
    sendMessage(message);
}

// MARK: Sınama

bool InputShareLink::selfTest() {
    // Mac'te CryptoKit ile üretildi: RFC 7748 ortak sırrı, kod "ABCD2345".
    Bytes alicePublic = hex("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a");
    Bytes bobPublic = hex("de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f");
    Bytes shared = hex("4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742");
    Bytes info = {'b', 'e', 'r', 't', 'h', '-', 's', 'h', 'a', 'r', 'e', '-', '1'};
    info.insert(info.end(), alicePublic.begin(), alicePublic.end());
    info.insert(info.end(), bobPublic.begin(), bobPublic.end());
    std::string token = "ABCD2345";
    Bytes keys = hkdf(Bytes(token.begin(), token.end()), shared, info, 64);
    bool okm = keys == hex("7b03c347b8ff458ed8c2415a4fbc3a968de1787fda5afe5bce3d09707267e6eb45fd15859f0831d6e28c0b996b579b3dfe93a848df0db5b79ac61638b856f6cf");
    bool ok = false;
    GcmKey key;
    key.set(Bytes(keys.begin(), keys.begin() + 32));
    Bytes sealed = gcm(key, 0, {0x50}, true, ok);
    bool seal = ok && sealed == hex("e599deb1f03619baa1e29fc0ea4878d009");
    Bytes opened = gcm(key, 0, sealed, false, ok);
    bool open = ok && opened == Bytes{0x50};
    return okm && seal && open && unbase64(base64(shared)) == shared;
}
