#include "../YMCGlassMotion.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    for (int w = 0; w <= 640; w++) for (int h = 0; h <= 160; h++) {
        YMCGlassMotion m = YMCGlassMotionForSize(w, h);
        assert(m.scale >= 1 && m.scale <= 1.12);
        assert(m.pressDuration >= 0.262 && m.pressDuration <= 0.315);
        assert(m.releaseDuration >= 0.359 && m.releaseDuration <= 0.4);
        assert(m.pressDamping > 0 && m.releaseDamping > 0);
    }
    assert(YMCGlassMotionForSize(340,44).scale < YMCGlassMotionForSize(120,44).scale);
    puts("Glass motion geometry: all 103201 sizes OK");
    return 0;
}
