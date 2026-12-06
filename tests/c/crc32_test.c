// CRC-32 benchmark
// computes CRC-32 over a byte buffer, checks against known value
#include "print.h"

#define MCYCLE 0xB00

static unsigned read_mcycle(void) {
  unsigned v;
  __asm__ volatile("csrr %0, %1" : "=r"(v) : "i"(MCYCLE));
  return v;
}

static unsigned crc32_byte(unsigned crc, unsigned char b) {
  crc ^= b;
  for (int i = 0; i < 8; i++) {
    if (crc & 1)
      crc = (crc >> 1) ^ 0xEDB88320;
    else
      crc >>= 1;
  }
  return crc;
}

#define N 256

static unsigned char buf[N];

int main(void) {
  for (int i = 0; i < N; i++)
    buf[i] = (unsigned char)i;

  unsigned t0 = read_mcycle();
  unsigned crc = 0xFFFFFFFF;
  for (int i = 0; i < N; i++)
    crc = crc32_byte(crc, buf[i]);
  crc ^= 0xFFFFFFFF;
  unsigned t1 = read_mcycle();

  // known CRC-32 of bytes 0x00..0xFF
  unsigned expected = 0x29058C73;

  printf_mini("crc32 %d bytes: %d cycles, crc=0x%x", N, t1 - t0, crc);
  if (crc != expected)
    printf_mini(" FAIL (expected 0x%x)\n", expected);
  else
    printf_mini(" ok\n");

  return (crc != expected) ? 1 : 0;
}
