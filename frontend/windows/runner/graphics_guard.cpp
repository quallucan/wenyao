#include "graphics_guard.h"

#include <windows.h>

#include <d3d11.h>

#include <cwchar>
#include <string>

namespace wenyao {
namespace {

std::wstring GetEnvironmentValue(const wchar_t* name) {
  const DWORD required = GetEnvironmentVariableW(name, nullptr, 0);
  if (required == 0) return {};
  std::wstring value(required, L'\0');
  const DWORD written = GetEnvironmentVariableW(name, value.data(), required);
  if (written == 0 || written >= required) return {};
  value.resize(written);
  return value;
}

bool EnvironmentEquals(const wchar_t* name, const wchar_t* expected) {
  const std::wstring value = GetEnvironmentValue(name);
  return !value.empty() && _wcsicmp(value.c_str(), expected) == 0;
}

bool IsD3D11HardwareAvailable() {
  HMODULE d3d11 = LoadLibraryW(L"d3d11.dll");
  if (d3d11 == nullptr) return false;
  const auto create_device = reinterpret_cast<PFN_D3D11_CREATE_DEVICE>(
      GetProcAddress(d3d11, "D3D11CreateDevice"));
  if (create_device == nullptr) {
    FreeLibrary(d3d11);
    return false;
  }

  static constexpr D3D_FEATURE_LEVEL kFeatureLevels[] = {
      D3D_FEATURE_LEVEL_11_0,
      D3D_FEATURE_LEVEL_10_1,
      D3D_FEATURE_LEVEL_10_0,
  };
  ID3D11Device* device = nullptr;
  ID3D11DeviceContext* device_context = nullptr;
  D3D_FEATURE_LEVEL selected_feature_level = D3D_FEATURE_LEVEL_10_0;
  const HRESULT result = create_device(
      nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, kFeatureLevels,
      static_cast<UINT>(sizeof(kFeatureLevels) / sizeof(kFeatureLevels[0])),
      D3D11_SDK_VERSION, &device, &selected_feature_level, &device_context);
  const bool available = SUCCEEDED(result) && device != nullptr;
  if (device_context != nullptr) device_context->Release();
  if (device != nullptr) device->Release();
  FreeLibrary(d3d11);
  return available;
}

}  // namespace

void ConfigureWindowsGraphics(flutter::DartProject& project) {
  flutter::GpuPreference preference = flutter::GpuPreference::LowPowerPreference;
  const std::wstring configured_preference =
      GetEnvironmentValue(L"WENYAO_GPU_PREFERENCE");
  if (_wcsicmp(configured_preference.c_str(), L"high") == 0) {
    preference = flutter::GpuPreference::HighPerformancePreference;
  } else if (_wcsicmp(configured_preference.c_str(), L"default") == 0) {
    preference = flutter::GpuPreference::NoPreference;
  } else if (_wcsicmp(configured_preference.c_str(), L"low") == 0) {
    preference = flutter::GpuPreference::LowPowerPreference;
  }
  project.set_gpu_preference(preference);

  if (EnvironmentEquals(L"WENYAO_RENDERER", L"software")) {
    project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
    SetEnvironmentVariableW(L"WENYAO_RENDERER_FALLBACK", L"forced_software");
    return;
  }
  if (EnvironmentEquals(L"WENYAO_RENDERER", L"hardware")) return;

  if (!IsD3D11HardwareAvailable()) {
    project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
    SetEnvironmentVariableW(L"WENYAO_RENDERER_FALLBACK",
                            L"d3d11_hardware_unavailable");
  }
}

void ConfigureWindowsGraphicsRetry(flutter::DartProject& project) {
  project.set_gpu_preference(flutter::GpuPreference::NoPreference);
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
  SetEnvironmentVariableW(L"WENYAO_RENDERER_FALLBACK", L"angle_init_failed");
}

}  // namespace wenyao
