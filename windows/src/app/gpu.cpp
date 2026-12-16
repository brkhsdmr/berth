#include "gpu.h"
#include <initializer_list>

#pragma comment(lib, "d3d11")
#pragma comment(lib, "dxgi")
#pragma comment(lib, "dcomp")

using Microsoft::WRL::ComPtr;

bool SceneGpu::ensure(ID2D1Factory1* factory) {
    if (d3d_ && d3d_->GetDeviceRemovedReason() == S_OK && factory_->IsCurrent()) return true;
    reset();
    // Ekran kartı yoksa (sanal makine, sürücüsüz kurulum) yazılım sürücüsü aynı işi yapar.
    for (D3D_DRIVER_TYPE type : {D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP}) {
        if (SUCCEEDED(D3D11CreateDevice(nullptr, type, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0,
                                        D3D11_SDK_VERSION, d3d_.ReleaseAndGetAddressOf(), nullptr, nullptr))) break;
    }
    ComPtr<IDXGIAdapter> adapter;
    if (!d3d_ || FAILED(d3d_.As(&dxgi_)) || FAILED(dxgi_->GetAdapter(adapter.GetAddressOf())) ||
        FAILED(adapter->GetParent(IID_PPV_ARGS(factory_.GetAddressOf()))) ||
        FAILED(factory->CreateDevice(dxgi_.Get(), d2d_.GetAddressOf())) ||
        FAILED(DCompositionCreateDevice(dxgi_.Get(), IID_PPV_ARGS(composition_.GetAddressOf())))) {
        reset();
        return false;
    }
    return true;
}

void SceneGpu::reset() {
    composition_.Reset();
    d2d_.Reset();
    factory_.Reset();
    dxgi_.Reset();
    d3d_.Reset();
}

void SceneGpu::trim() {
    if (!d3d_) return;
    d2d_->ClearResources(0);
    ComPtr<ID3D11DeviceContext> immediate;
    d3d_->GetImmediateContext(immediate.GetAddressOf());
    // Bırakılan yüzeyler komut kuyruğu boşalınca gerçekten silinir.
    immediate->ClearState();
    immediate->Flush();
    dxgi_->Trim();
}

bool SceneSurface::create(SceneGpu& gpu, HWND hwnd, UINT width, UINT height, Kind kind) {
    release();
    if (!gpu.d2d_ || !width || !height) return false;
    const bool transparent = kind == Kind::Transparent;

    DXGI_SWAP_CHAIN_DESC1 desc{};
    desc.Width = width;
    desc.Height = height;
    desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    desc.BufferCount = transparent ? 2 : 1;
    desc.Scaling = DXGI_SCALING_STRETCH;
    desc.SwapEffect = transparent ? DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL : DXGI_SWAP_EFFECT_DISCARD;
    desc.AlphaMode = transparent ? DXGI_ALPHA_MODE_PREMULTIPLIED : DXGI_ALPHA_MODE_UNSPECIFIED;
    HRESULT hr = transparent
        ? gpu.factory_->CreateSwapChainForComposition(gpu.d3d_.Get(), &desc, nullptr, chain_.GetAddressOf())
        : gpu.factory_->CreateSwapChainForHwnd(gpu.d3d_.Get(), hwnd, &desc, nullptr, nullptr, chain_.GetAddressOf());

    ComPtr<IDXGISurface> surface;
    ComPtr<ID2D1Bitmap1> bitmap;
    auto props = D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, transparent ? D2D1_ALPHA_MODE_PREMULTIPLIED : D2D1_ALPHA_MODE_IGNORE), 96, 96);
    if (FAILED(hr) || FAILED(chain_->GetBuffer(0, IID_PPV_ARGS(surface.GetAddressOf()))) ||
        FAILED(gpu.d2d_->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, context_.GetAddressOf())) ||
        FAILED(context_->CreateBitmapFromDxgiSurface(surface.Get(), &props, bitmap.GetAddressOf()))) {
        release();
        return false;
    }
    context_->SetTarget(bitmap.Get());

    if (transparent) {
        // Saydam zeminde ClearType harflerin kenarına renk bırakır.
        context_->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
        composition_ = gpu.composition_;
        if (FAILED(composition_->CreateTargetForHwnd(hwnd, TRUE, target_.GetAddressOf())) ||
            FAILED(composition_->CreateVisual(visual_.GetAddressOf())) ||
            FAILED(visual_->SetContent(chain_.Get())) || FAILED(target_->SetRoot(visual_.Get())) ||
            FAILED(composition_->Commit())) {
            release();
            return false;
        }
    }
    return true;
}

void SceneSurface::release() {
    if (target_) target_->SetRoot(nullptr);
    visual_.Reset();
    target_.Reset();
    if (composition_) composition_->Commit();
    composition_.Reset();
    if (context_) context_->SetTarget(nullptr);
    context_.Reset();
    chain_.Reset();
}

bool SceneSurface::present() {
    if (!context_) return true;
    HRESULT hr = context_->EndDraw();
    // Dikey eşleme beklenmez: kaydırmada iki pencere art arda sunulur, beklemek kareyi ikiye katlardı.
    // Yırtılma olmaz, birleştirmeyi DWM yapar.
    if (SUCCEEDED(hr)) hr = chain_->Present(0, 0);
    return hr != D2DERR_RECREATE_TARGET && hr != DXGI_ERROR_DEVICE_REMOVED && hr != DXGI_ERROR_DEVICE_RESET;
}
