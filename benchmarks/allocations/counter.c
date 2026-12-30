// Counts the heap allocations of a Mojo program between two calls of
// `alloc_mark`, and prints where each one comes from if ALLOC_TRACE is set.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <execinfo.h>
#include <stdio.h>
#include <stdlib.h>

static int counting;
static long count, bytes;

void alloc_mark(int on) {
  counting = on;
  if (!on) fprintf(stderr, "TOTAL %ld %ld\n", count, bytes);
}

// What every allocation of Mojo calls. LD_PRELOAD puts this one first.
void *KGEN_CompilerRT_AlignedAlloc(size_t alignment, size_t size) {
  static void *(*next)(size_t, size_t);
  if (!next) next = dlsym(RTLD_NEXT, "KGEN_CompilerRT_AlignedAlloc");
  if (counting) {
    count++;
    bytes += size;
    if (getenv("ALLOC_TRACE")) {
      void *frames[14];
      int depth = backtrace(frames, 14);
      fprintf(stderr, "ALLOC %zu", size);
      for (int i = 1; i < depth; i++) {
        Dl_info info;
        if (dladdr(frames[i], &info) && info.dli_fbase)
          fprintf(stderr, " %lx",
                  (long)((char *)frames[i] - (char *)info.dli_fbase) - 1);
      }
      fputc('\n', stderr);
    }
  }
  return next(alignment, size);
}
