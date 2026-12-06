// bubble sort benchmark
// sorts an array, verifies order, prints cycle count
#include "print.h"

#define MCYCLE 0xB00

static unsigned read_mcycle(void) {
  unsigned v;
  __asm__ volatile("csrr %0, %1" : "=r"(v) : "i"(MCYCLE));
  return v;
}

#define N 64

static int arr[N];

static void bsort(int *a, int n) {
  for (int i = 0; i < n - 1; i++) {
    for (int j = 0; j < n - 1 - i; j++) {
      if (a[j] > a[j + 1]) {
        int t = a[j];
        a[j] = a[j + 1];
        a[j + 1] = t;
      }
    }
  }
}

int main(void) {
  // fill with descending values (worst case)
  for (int i = 0; i < N; i++)
    arr[i] = N - i;

  unsigned t0 = read_mcycle();
  bsort(arr, N);
  unsigned t1 = read_mcycle();

  // verify sorted
  int err = 0;
  for (int i = 0; i < N - 1; i++) {
    if (arr[i] > arr[i + 1]) err++;
  }

  printf_mini("bsort %d ints: %d cycles", N, t1 - t0);
  if (err)
    printf_mini(" FAIL (%d errors)\n", err);
  else
    printf_mini(" ok\n");

  return err;
}
