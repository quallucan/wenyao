#include "graphics_guard.h"

#include <gtk/gtk.h>

#include <cctype>
#include <cerrno>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

namespace wenyao {
namespace {

std::vector<std::string> saved_arguments;
std::vector<char*> saved_argv;

bool EnvironmentEquals(const char* name, const char* expected) {
  const char* value = std::getenv(name);
  return value != nullptr && std::strcmp(value, expected) == 0;
}

std::string ReadSmallFile(const char* path) {
  int descriptor = -1;
  do {
    descriptor = open(path, O_RDONLY);
  } while (descriptor < 0 && errno == EINTR);
  if (descriptor < 0) return {};

  char buffer[4096];
  ssize_t bytes_read = -1;
  do {
    bytes_read = read(descriptor, buffer, sizeof(buffer));
  } while (bytes_read < 0 && errno == EINTR);
  close(descriptor);
  if (bytes_read <= 0) return {};
  return std::string(buffer, static_cast<size_t>(bytes_read));
}

std::string TrimWhitespace(const std::string& value) {
  size_t begin = 0;
  while (begin < value.size() &&
         std::isspace(static_cast<unsigned char>(value[begin])) != 0) {
    ++begin;
  }
  size_t end = value.size();
  while (end > begin &&
         std::isspace(static_cast<unsigned char>(value[end - 1])) != 0) {
    --end;
  }
  return value.substr(begin, end - begin);
}

// Returns the end of a numeric major.minor[.patch] token, or npos when the
// token does not contain at least two numeric components.
size_t NumericVersionEnd(const std::string& value, size_t begin) {
  size_t cursor = begin;
  int components = 0;
  while (true) {
    if (cursor >= value.size() ||
        std::isdigit(static_cast<unsigned char>(value[cursor])) == 0) {
      return std::string::npos;
    }
    while (cursor < value.size() &&
           std::isdigit(static_cast<unsigned char>(value[cursor])) != 0) {
      ++cursor;
    }
    ++components;
    if (cursor >= value.size() || value[cursor] != '.') break;
    ++cursor;
  }
  return components >= 2 ? cursor : std::string::npos;
}

std::string KernelModuleVersionFromProc(const std::string& contents) {
  const std::string marker = "Kernel Module";
  const size_t marker_position = contents.find(marker);
  if (marker_position == std::string::npos) return {};
  size_t cursor = marker_position + marker.size();
  while (cursor < contents.size()) {
    if (std::isdigit(static_cast<unsigned char>(contents[cursor])) != 0) {
      const size_t end = NumericVersionEnd(contents, cursor);
      if (end != std::string::npos) {
        return contents.substr(cursor, end - cursor);
      }
    }
    ++cursor;
  }
  return {};
}

std::string ReadNvidiaKernelVersion() {
  const std::string sysfs_version =
      TrimWhitespace(ReadSmallFile("/sys/module/nvidia/version"));
  if (!sysfs_version.empty()) return sysfs_version;
  return KernelModuleVersionFromProc(
      ReadSmallFile("/proc/driver/nvidia/version"));
}

std::string UserspaceLibraryVersion(const char* resolved_path) {
  const std::string path(resolved_path);
  const size_t suffix_marker = path.rfind(".so.");
  if (suffix_marker == std::string::npos) return {};
  const size_t version_begin = suffix_marker + 4;
  const size_t version_end = NumericVersionEnd(path, version_begin);
  // Unresolved interface-only suffixes such as .so.0 and .so.1 are not
  // userspace driver versions.
  if (version_end == std::string::npos || version_end != path.size()) {
    return {};
  }
  return path.substr(version_begin, version_end - version_begin);
}

bool CheckNvidiaDriverMismatch() {
  const std::string kernel_version = ReadNvidiaKernelVersion();
  if (kernel_version.empty()) return false;

  static constexpr const char* kLibraryDirectories[] = {
      "/usr/lib/x86_64-linux-gnu",
      "/usr/lib/aarch64-linux-gnu",
      "/usr/lib64",
      "/usr/lib",
      "/lib/x86_64-linux-gnu",
      "/lib/aarch64-linux-gnu",
      "/lib64",
      "/usr/lib/x86_64-linux-gnu/nvidia/current",
  };
  static constexpr const char* kLibraryNames[] = {
      "libEGL_nvidia.so.0",
      "libGLX_nvidia.so.0",
  };

  for (const char* directory : kLibraryDirectories) {
    for (const char* library_name : kLibraryNames) {
      const std::string candidate =
          std::string(directory) + "/" + library_name;
      char resolved_path[PATH_MAX];
      if (realpath(candidate.c_str(), resolved_path) == nullptr) continue;
      const std::string userspace_version =
          UserspaceLibraryVersion(resolved_path);
      if (!userspace_version.empty() && userspace_version != kernel_version) {
        const std::string detail = "kernel=" + kernel_version +
                                   ",userspace=" + userspace_version;
        EnableLinuxSoftwareRendering("nvidia_driver_mismatch",
                                     detail.c_str());
        return true;
      }
    }
  }
  return false;
}

void LogProbeError(const char* stage, const GError* error) {
  std::fprintf(stderr, "[wenyao graphics] GL probe %s failed: %s\n", stage,
               error != nullptr ? error->message : "unknown error");
}

[[noreturn]] void RunGlProbeChild() {
  // A wedged driver must never be able to hang application startup.
  alarm(3);
  if (!gtk_init_check(nullptr, nullptr)) {
    // The parent remains responsible for reporting ordinary display errors.
    _exit(0);
  }
  GdkScreen* screen = gdk_screen_get_default();
  if (screen == nullptr) _exit(0);

  GdkWindowAttr attributes{};
  attributes.window_type = GDK_WINDOW_TOPLEVEL;
  attributes.wclass = GDK_INPUT_OUTPUT;
  attributes.width = 16;
  attributes.height = 16;
  GdkWindow* window = gdk_window_new(nullptr, &attributes, 0);
  if (window == nullptr) {
    std::fprintf(stderr,
                 "[wenyao graphics] GL probe window creation failed\n");
    _exit(2);
  }

  GError* error = nullptr;
  GdkGLContext* context = gdk_window_create_gl_context(window, &error);
  if (context == nullptr) {
    LogProbeError("context creation", error);
    g_clear_error(&error);
    gdk_window_destroy(window);
    _exit(2);
  }
  if (!gdk_gl_context_realize(context, &error)) {
    LogProbeError("realization", error);
    g_clear_error(&error);
    g_object_unref(context);
    gdk_window_destroy(window);
    _exit(2);
  }
  gdk_gl_context_make_current(context);
  gdk_gl_context_clear_current();
  g_object_unref(context);
  gdk_window_destroy(window);
  _exit(0);
}

void ProbeGlContext() {
  const pid_t child = fork();
  if (child < 0) {
    std::fprintf(stderr, "[wenyao graphics] unable to fork GL probe: %s\n",
                 std::strerror(errno));
    EnableLinuxSoftwareRendering("gl_probe_failed", "");
    return;
  }
  if (child == 0) RunGlProbeChild();

  int status = 0;
  pid_t result = -1;
  do {
    result = waitpid(child, &status, 0);
  } while (result < 0 && errno == EINTR);
  if (result < 0) {
    std::fprintf(stderr, "[wenyao graphics] unable to wait for GL probe: %s\n",
                 std::strerror(errno));
    EnableLinuxSoftwareRendering("gl_probe_failed", "");
    return;
  }
  if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
    if (WIFSIGNALED(status)) {
      std::fprintf(stderr,
                   "[wenyao graphics] GL probe terminated by signal %d\n",
                   WTERMSIG(status));
    }
    EnableLinuxSoftwareRendering("gl_probe_failed", "");
  }
}

void SaveProcessArguments(int argc, char** argv) {
  if (!saved_argv.empty()) return;
  if (argc <= 0 || argv == nullptr) {
    saved_arguments.emplace_back("ai_translator");
  } else {
    for (int index = 0; index < argc; ++index) {
      saved_arguments.emplace_back(argv[index] != nullptr ? argv[index] : "");
    }
  }
  saved_argv.reserve(saved_arguments.size() + 1);
  for (std::string& argument : saved_arguments) {
    saved_argv.push_back(argument.data());
  }
  saved_argv.push_back(nullptr);
}

void CloseNonStandardDescriptors() {
  DIR* directory = opendir("/proc/self/fd");
  if (directory != nullptr) {
    const int directory_descriptor = dirfd(directory);
    std::vector<int> descriptors;
    while (dirent* entry = readdir(directory)) {
      char* end = nullptr;
      errno = 0;
      const long value = std::strtol(entry->d_name, &end, 10);
      if (errno != 0 || end == entry->d_name || *end != '\0' || value < 3 ||
          value > INT_MAX) {
        continue;
      }
      const int descriptor = static_cast<int>(value);
      if (descriptor != directory_descriptor) descriptors.push_back(descriptor);
    }
    closedir(directory);
    for (int descriptor : descriptors) close(descriptor);
    return;
  }

  // /proc is expected on Linux, but retain a bounded fallback for restricted
  // containers. Closing these descriptors gives spawned sidecars stdin EOF.
  long maximum = sysconf(_SC_OPEN_MAX);
  if (maximum < 0) maximum = 256;
  static constexpr long kDescriptorScanLimit = 65536;
  if (maximum > kDescriptorScanLimit) maximum = kDescriptorScanLimit;
  for (long descriptor = 3; descriptor < maximum; ++descriptor) {
    close(static_cast<int>(descriptor));
  }
}

}  // namespace

void EnableLinuxSoftwareRendering(const char* reason, const char* detail) {
  const char* effective_reason = reason != nullptr ? reason : "unknown";
  setenv("LIBGL_ALWAYS_SOFTWARE", "1", 1);
  // Respect an explicitly selected Gallium driver, while defaulting to the
  // universally available Mesa llvmpipe renderer.
  setenv("GALLIUM_DRIVER", "llvmpipe", 0);
  setenv("__GLX_VENDOR_LIBRARY_NAME", "mesa", 1);

  static constexpr const char* kMesaVendorCandidates[] = {
      "/usr/share/glvnd/egl_vendor.d/50_mesa.json",
      "/etc/glvnd/egl_vendor.d/50_mesa.json",
      "/usr/local/share/glvnd/egl_vendor.d/50_mesa.json",
  };
  std::string mesa_vendor_path;
  for (const char* candidate : kMesaVendorCandidates) {
    if (access(candidate, R_OK) == 0) {
      mesa_vendor_path = candidate;
      break;
    }
  }
  if (mesa_vendor_path.empty()) {
    DIR* vendor_directory = opendir("/usr/share/glvnd/egl_vendor.d");
    if (vendor_directory != nullptr) {
      while (dirent* entry = readdir(vendor_directory)) {
        const std::string name = entry->d_name;
        if (name.find("mesa") == std::string::npos ||
            name.size() < 5 ||
            name.compare(name.size() - 5, 5, ".json") != 0) {
          continue;
        }
        mesa_vendor_path =
            "/usr/share/glvnd/egl_vendor.d/" + name;
        break;
      }
      closedir(vendor_directory);
    }
  }
  if (!mesa_vendor_path.empty()) {
    setenv("__EGL_VENDOR_LIBRARY_FILENAMES", mesa_vendor_path.c_str(), 1);
  }
  setenv("WENYAO_SOFTWARE_FALLBACK_ACTIVE", "1", 1);
  setenv("WENYAO_RENDERER_FALLBACK", effective_reason, 1);
  if (detail != nullptr && *detail != '\0') {
    setenv("WENYAO_RENDERER_DETAIL", detail, 1);
  }

  if (detail != nullptr && *detail != '\0') {
    std::fprintf(stderr,
                 "[wenyao graphics] software rendering enabled: reason=%s, "
                 "%s\n",
                 effective_reason, detail);
  } else {
    std::fprintf(stderr,
                 "[wenyao graphics] software rendering enabled: reason=%s\n",
                 effective_reason);
  }
}

void PrepareLinuxGraphics(int argc, char** argv) {
  SaveProcessArguments(argc, argv);
  if (EnvironmentEquals("WENYAO_SOFTWARE_FALLBACK_ACTIVE", "1")) return;

  if (EnvironmentEquals("WENYAO_RENDERER", "software")) {
    EnableLinuxSoftwareRendering("forced_software", "");
    return;
  }
  if (EnvironmentEquals("WENYAO_RENDERER", "hardware")) return;

  if (CheckNvidiaDriverMismatch()) return;
  const bool has_display = std::getenv("DISPLAY") != nullptr ||
                           std::getenv("WAYLAND_DISPLAY") != nullptr;
  if (!EnvironmentEquals("LIBGL_ALWAYS_SOFTWARE", "1") && has_display) {
    ProbeGlContext();
  }
}

bool ShouldArmFirstFrameWatchdog() {
  return !EnvironmentEquals("WENYAO_SOFTWARE_FALLBACK_ACTIVE", "1") &&
         !EnvironmentEquals("WENYAO_RENDERER", "hardware") &&
         !EnvironmentEquals("WENYAO_RENDERER", "software");
}

[[noreturn]] void RestartWithLinuxSoftwareRendering(const char* reason) {
  EnableLinuxSoftwareRendering(reason, "");
  std::fflush(nullptr);
  CloseNonStandardDescriptors();
  execv("/proc/self/exe", saved_argv.data());
  const int exec_error = errno;
  std::fprintf(stderr, "[wenyao graphics] software-renderer restart failed: %s\n",
               std::strerror(exec_error));
  _exit(127);
}

}  // namespace wenyao
