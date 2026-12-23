// Mac'in klavyesini ve faresini kullanma: Mac'teki Berth'e ikinci bir bağlantı açılır, Mac'ten
// gelen tuş, tık, hareket ve kaydırma SendInput ile basılır. Shift basılıyken imleç bir kenara
// itilince Mac'e bildirilir; Mac denetimi Mac'e ya da öbür Windows'a geçirir. Pano (düz metin)
// iki yönde eşitlenir.
//
// Şifreleme: X25519 ile ortak sır, HKDF-SHA256 (tuz: eşleştirme kodu) ile iki yönlü AES-256-GCM.
// Kod ağdan geçmez. Ayrıntılar Mac'teki ShareLink.swift ile aynı.
#pragma once
#include <windows.h>
#include <atomic>
#include <cstdint>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>
#include "text.h"

/// Bağlantı boyunca saklanan AES-256-GCM anahtarı (BCrypt anahtar tutamacı).
class GcmKey {
public:
    GcmKey() = default;
    GcmKey(const GcmKey&) = delete;
    GcmKey& operator=(const GcmKey&) = delete;
    ~GcmKey();
    bool set(const std::vector<uint8_t>& key);
    void reset();
    bool valid() const { return handle_ != nullptr; }
    void* handle() const { return handle_; }

private:
    void* handle_ = nullptr;
};

class InputShareLink {
public:
    ~InputShareLink();
    /// Boş adres bağlantıyı kapatır.
    void configure(const std::wstring& host, const std::wstring& token);
    std::wstring status() const;

    /// Şifreleme sınaması (--share-selftest): Mac'teki CryptoKit sonuçlarıyla karşılaştırır.
    static bool selfTest();

private:
    void run(std::wstring host, std::string token);
    void stop();
    void setStatus(const std::wstring& s);
    bool sendMessage(const std::vector<uint8_t>& plain);
    void handle(const std::vector<uint8_t>& message);
    void releaseAll();
    void moveBy(int dx, int dy);
    void clipboardLoop();
    void sendClipboard();

    std::thread thread_, clipboardThread_;
    std::atomic<bool> running_{false};
    std::atomic<unsigned long long> socket_{~0ull};
    std::atomic<HWND> clipboardWindow_{nullptr};
    mutable std::mutex lock_;
    std::mutex sendLock_;
    std::wstring status_ = tx(L"Kapalı", L"Off");
    std::wstring host_, token_;

    // Oturum (ağ iş parçacığı; gönderme sendLock_ altında).
    GcmKey sendKey_, receiveKey_;
    uint64_t sendCounter_ = 0, receiveCounter_ = 0;
    std::atomic<bool> ready_{false};

    // Denetim bu bilgisayardayken.
    bool active_ = false;
    int pushEdge_ = -1, push_ = 0;
    ULONGLONG lastExit_ = 0;
    std::set<uint32_t> pressedKeys_;
    std::set<int> pressedButtons_;
    std::wstring lastReceived_;
};
