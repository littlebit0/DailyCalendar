#ifndef DAILY_MINI_CALENDAR_LAYOUT_H_
#define DAILY_MINI_CALENDAR_LAYOUT_H_
// Pure (Flutter-free, Win32-free) sizes of the mini calendar, so a test can
// compile them on their own (#1497). All values are physical pixels.
#include <algorithm>
#include <initializer_list>

namespace daily_widgets {

struct PopupBounds {
  int left = 0;
  int top = 0;
  int width = 0;
  int height = 0;
};

// Moves a popup that wants to be at [wanted] into the work area, and makes it
// smaller only when the work area is.
inline PopupBounds FitPopup(PopupBounds wanted, int work_left, int work_top,
                            int work_right, int work_bottom) {
  wanted.width = std::min(wanted.width, std::max(1, work_right - work_left));
  wanted.height = std::min(wanted.height, std::max(1, work_bottom - work_top));
  wanted.left = std::clamp(wanted.left, work_left,
                           std::max(work_left, work_right - wanted.width));
  wanted.top = std::clamp(wanted.top, work_top,
                          std::max(work_top, work_bottom - wanted.height));
  return wanted;
}

struct TodayLayout {
  int available = 0;     // From the first event row to the end of the window.
  int row = 0;           // One event row.
  int more_label = 0;    // The "+N more" line.
  int gap = 0;           // Used instead when nothing is hidden.
  int dday_section = 0;  // Heading and one D-day; 0 without D-days.
};

// How many of today's events to draw: up to four, fewer when that is what
// leaves room for one D-day. [already_hidden] events are not in the snapshot.
inline int VisibleTodayEvents(const TodayLayout& layout, int events,
                              int already_hidden) {
  const int most = std::min(events, 4);
  for (const int section : {layout.dday_section, 0}) {
    for (int visible = most; visible > 0; --visible) {
      const bool hides = events - visible + already_hidden > 0;
      const int used =
          visible * layout.row + (hides ? layout.more_label : layout.gap);
      if (used + section <= layout.available) return visible;
    }
  }
  return std::min(most, 1);
}

}  // namespace daily_widgets

#endif  // DAILY_MINI_CALENDAR_LAYOUT_H_
