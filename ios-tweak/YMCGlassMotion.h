// Adapted from liquid-glass's glass-tab-bar-motion.ts (size-aware press/release).
// MIT, see THIRD_PARTY_LIQUID_GLASS.md. UIKit supplies the spring and rendering.
#ifndef YMC_GLASS_MOTION_H
#define YMC_GLASS_MOTION_H
#include <math.h>

typedef struct {
    double scale, pressDuration, pressDamping, releaseDuration, releaseDamping;
} YMCGlassMotion;

static inline double YMCGlassUnit(double x) { return fmin(1.0, fmax(0.0, x)); }

static inline YMCGlassMotion YMCGlassMotionForSize(double w, double h) {
    double longest = fmax(w, h);
    double t = longest < 120 ? 0 : YMCGlassUnit((fmin(w, h) - 44) / 116);
    double s = longest < 120 ? 0 : YMCGlassUnit((longest - 44) / 116);
    // Keep an iOS setting row from overlapping neighbors at small widths.
    double scale = longest > 0 ? fmin(1.12, 1 + (16 - 12*t)/longest) : 1;
    return (YMCGlassMotion){scale, 0.262 + 0.052*s, 0.625, 0.4 - 0.04*s, 0.375 + 0.225*s};
}
#endif
