#pragma once
#include <windows.h>
#include <d2d1_1.h>
#include <d3d11.h>
#include <dcomp.h>
#include <dxgi1_3.h>
#include <wrl/client.h>

/// Sahnenin iki penceresinin ortak ekran kartı aygıtı.
///
/// Aygıt kurmak pahalıdır: sahne kapanınca hemen bırakılmaz, yalnızca ara bellekleri boşaltılır.
/// Ekran boyutundaki yüzeyler (`SceneSurface`) ise her kapanışta bırakılır.
class SceneGpu {
public:
    /// Aygıtı hazırlar. Sürücü yenilendiyse ya da ekran kartı düzeni değiştiyse (RDP'ye bağlanma gibi)
    /// yeniden kurar; eski aygıtla oluşturulan yüzeyler ve görüntüler önceden bırakılmış olmalı.
    bool ensure(ID2D1Factory1* factory);
    void reset();
    /// Sahne kapanınca: sürücünün ve Direct2D'nin ara belleklerini geri verir.
    void trim();

private:
    friend class SceneSurface;
    Microsoft::WRL::ComPtr<ID3D11Device> d3d_;
    Microsoft::WRL::ComPtr<IDXGIDevice3> dxgi_;
    Microsoft::WRL::ComPtr<IDXGIFactory2> factory_;
    Microsoft::WRL::ComPtr<ID2D1Device> d2d_;
    Microsoft::WRL::ComPtr<IDCompositionDevice> composition_;
};

/// Bir pencerenin çizim yüzeyi.
class SceneSurface {
public:
    enum class Kind {
        /// Opak zemin. Çizim pencerenin kendi yüzeyine kopyalanır: DWM önizlemeleri onun üstüne biner.
        Opaque,
        /// Saydam katman (pencere `WS_EX_NOREDIRECTIONBITMAP` olmalı). Kare ekran kartında kalır, birleştirmeyi DWM yapar.
        Transparent,
    };

    bool create(SceneGpu& gpu, HWND hwnd, UINT width, UINT height, Kind kind);
    void release();
    /// Yüzey yoksa nullptr.
    ID2D1DeviceContext* context() const { return context_.Get(); }
    /// `EndDraw` ve sunum. Aygıt kaybolduysa false.
    bool present();

private:
    Microsoft::WRL::ComPtr<ID2D1DeviceContext> context_;
    Microsoft::WRL::ComPtr<IDXGISwapChain1> chain_;
    Microsoft::WRL::ComPtr<IDCompositionDevice> composition_;
    Microsoft::WRL::ComPtr<IDCompositionTarget> target_;
    Microsoft::WRL::ComPtr<IDCompositionVisual> visual_;
};
