#include "my_application.h"

#include "graphics_guard.h"

int main(int argc, char** argv) {
  wenyao::PrepareLinuxGraphics(argc, argv);
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
