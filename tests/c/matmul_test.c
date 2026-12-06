// matrix multiply benchmark
// 8x8 integer matmul, checks result, prints cycle count
#include "print.h"

#define MCYCLE 0xB00

static unsigned read_mcycle(void) {
  unsigned v;
  __asm__ volatile("csrr %0, %1" : "=r"(v) : "i"(MCYCLE));
  return v;
}

#define DIM 8

static int a[DIM][DIM];
static int b[DIM][DIM];
static int c[DIM][DIM];

static void matmul(int n) {
  for (int i = 0; i < n; i++) {
    for (int j = 0; j < n; j++) {
      int sum = 0;
      for (int k = 0; k < n; k++)
        sum += a[i][k] * b[k][j];
      c[i][j] = sum;
    }
  }
}

int main(void) {
  // a = identity, b = counting
  for (int i = 0; i < DIM; i++) {
    for (int j = 0; j < DIM; j++) {
      a[i][j] = (i == j) ? 1 : 0;
      b[i][j] = i * DIM + j + 1;
    }
  }

  unsigned t0 = read_mcycle();
  matmul(DIM);
  unsigned t1 = read_mcycle();

  // c should equal b (identity * b = b)
  int err = 0;
  for (int i = 0; i < DIM; i++) {
    for (int j = 0; j < DIM; j++) {
      if (c[i][j] != b[i][j]) err++;
    }
  }

  printf_mini("matmul %dx%d: %d cycles", DIM, DIM, t1 - t0);
  if (err)
    printf_mini(" FAIL (%d errors)\n", err);
  else
    printf_mini(" ok\n");

  return err;
}
