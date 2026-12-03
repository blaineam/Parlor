// SPDX-License-Identifier: AGPL-3.0-or-later
// retro_log_printf_t is variadic, which stable Rust cannot define. Messages go to stderr only when
// PARLOR_CORE_LOG is set (debugging a core); otherwise they are dropped.
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>

void parlor_log_printf(int level, const char *fmt, ...) {
    static int on = -1;
    if (on < 0) on = getenv("PARLOR_CORE_LOG") != NULL;
    if (!on) return;
    static const char *names[] = { "DEBUG", "INFO", "WARN", "ERROR" };
    char buf[2048];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    fprintf(stderr, "[core %s] %s", names[level & 3], buf);
}
