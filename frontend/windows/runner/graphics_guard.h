#ifndef WENYAO_WINDOWS_RUNNER_GRAPHICS_GUARD_H_
#define WENYAO_WINDOWS_RUNNER_GRAPHICS_GUARD_H_

#include <flutter/dart_project.h>

namespace wenyao {

// Applies the hybrid-GPU preference and verifies hardware D3D11 availability
// before Flutter creates a window or rendering surface.
void ConfigureWindowsGraphics(flutter::DartProject& project);

// Applies the conservative settings used for the single window-creation retry.
void ConfigureWindowsGraphicsRetry(flutter::DartProject& project);

}  // namespace wenyao

#endif  // WENYAO_WINDOWS_RUNNER_GRAPHICS_GUARD_H_
