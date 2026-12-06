// memcpy benchmark
// copies a block, verifies contents, prints cycle count
#include "print.h"

#define MCYCLE 0xB00

static unsigned read_mcycle(void) {
  unsigned v;
  __asm__ volatile("csrr %0, %1" : "=r"(v) : "i"(MCYCLE));
  return v;
}

#define N 128

static int src[N];
static int dst[N];

static void my_memcpy(void *d, const void *s, unsigned n) {
  char *dd = (char *)d;
  const char *ss = (const char *)s;
  while (n--)
    *dd++ = *ss++;
}

int main(void) {
  for (int i = 0; i < N; i++)
    src[i] = i * 0x01010101;

  unsigned t0 = read_mcycle();
  my_memcpy(dst, src, sizeof(src));
  unsigned t1 = read_mcycle();

  // verify
  int err = 0;
  for (int i = 0; i < N; i++) {
    if (dst[i] != src[i]) err++;
  }

  printf_mini("memcpy %d bytes: %d cycles", N * 4, t1 - t0);
  if (err)
    printf_mini(" FAIL (%d errors)\n", err);
  else
    printf_mini(" ok\n");

  return err;
}
