#ifndef DEVICE_CONTROLLER_WINDOW_BOUNDS_H_
#define DEVICE_CONTROLLER_WINDOW_BOUNDS_H_
#include <algorithm>
#include <cstdint>
namespace window_bounds {
struct Rect { int x, y, width, height; };
inline Rect Fit(Rect desired, Rect work, int margin) {
  const int inset_x = std::min(std::max(0, margin), std::max(0, (work.width - 1) / 2));
  const int inset_y = std::min(std::max(0, margin), std::max(0, (work.height - 1) / 2));
  const int available_width = std::max(1, work.width - 2 * inset_x);
  const int available_height = std::max(1, work.height - 2 * inset_y);
  const int width = std::clamp(desired.width, 1, available_width);
  const int height = std::clamp(desired.height, 1, available_height);
  return {std::clamp(desired.x, work.x + inset_x, work.x + work.width - inset_x - width),
          std::clamp(desired.y, work.y + inset_y, work.y + work.height - inset_y - height), width, height};
}
inline Rect Default(Rect work, unsigned int dpi, unsigned int width, unsigned int height) {
  const int w = static_cast<int>(static_cast<int64_t>(width) * dpi / 96);
  const int h = static_cast<int>(static_cast<int64_t>(height) * dpi / 96);
  return Fit({work.x + (work.width - w) / 2, work.y + (work.height - h) / 2, w, h}, work, static_cast<int>(16 * dpi / 96));
}
inline Rect Restore(Rect saved, Rect work, unsigned int saved_dpi, unsigned int dpi) {
  if (saved_dpi >= 48 && saved_dpi <= 768 && dpi != saved_dpi) {
    saved.width = static_cast<int>(static_cast<int64_t>(saved.width) * dpi / saved_dpi);
    saved.height = static_cast<int>(static_cast<int64_t>(saved.height) * dpi / saved_dpi);
  }
  return Fit(saved, work, static_cast<int>(16 * dpi / 96));
}
}
#endif
