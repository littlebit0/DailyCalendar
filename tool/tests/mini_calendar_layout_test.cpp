// Size and rows of the Windows mini calendar (#1497).
#include <cassert>
#include <iostream>

#include "../../windows/runner/mini_calendar_layout.h"

using daily_widgets::FitPopup;
using daily_widgets::PopupBounds;
using daily_widgets::VisibleTodayEvents;

// Rounds as Win32 MulDiv does.
static int Scale(int logical, int percent) { return (logical * percent + 50) / 100; }

// The popup beside the tray of a screen with a 48 px (unscaled) bottom taskbar.
static PopupBounds Open(int screen_width, int screen_height, int percent) {
  const int bottom = screen_height - Scale(48, percent);
  return FitPopup({screen_width - 100 - Scale(440, percent),
                   screen_height - 20 - Scale(708, percent),
                   Scale(440, percent), Scale(700, percent)},
                  0, 0, screen_width, bottom);
}

// The rows for a window of that height, as Paint measures them.
static int Rows(int window_height, int percent, int events, int remaining, bool ddays) {
  const auto scale = [percent](int value) { return Scale(value, percent); };
  const int top = scale(54) + scale(2) + scale(23) + 6 * scale(39) + scale(17) + scale(28);
  const int client = window_height - 2;  // WS_BORDER
  return VisibleTodayEvents({client - top, scale(38), scale(20), scale(6),
                             ddays ? scale(25) + scale(36) + scale(10) : 0},
                            events, remaining);
}

int main() {
  for (const int percent : {100, 125, 150, 175}) {
    const auto popup = Open(1920, 1080, percent);
    assert(popup.left >= 0 && popup.top >= 0);
    assert(popup.left + popup.width <= 1920);
    assert(popup.top + popup.height <= 1080 - Scale(48, percent));
    assert(popup.width == Scale(440, percent));
    // A tall enough screen keeps the size and the four rows it had.
    if (percent <= 125) assert(popup.height == Scale(700, percent));
    assert(Rows(popup.height, percent, 4, 0, true) == (percent == 175 ? 3 : 4));
    assert(Rows(popup.height, percent, 4, 5, true) == (percent == 175 ? 3 : 4));
    assert(Rows(popup.height, percent, 2, 0, true) == 2);
    assert(Rows(popup.height, percent, 0, 0, true) == 0);
    // Without D-days nothing makes room for one.
    assert(Rows(popup.height, percent, 4, 0, false) == 4);
  }
  // A work area right of and below the origin, smaller than the popup.
  const auto small = FitPopup({0, 0, 440, 700}, 1920, 40, 2220, 640);
  assert(small.left == 1920 && small.top == 40 && small.width == 300 && small.height == 600);
  // Too short for any D-day: the events that fit are still drawn.
  assert(Rows(Scale(464, 150), 150, 4, 0, true) == 2);
  assert(Rows(300, 100, 4, 0, true) == 1);
  std::cout << "mini calendar layout checks passed\n";
  return 0;
}
