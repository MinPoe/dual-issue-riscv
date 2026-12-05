// simplest C test - just returns 0 (pass)
int main(void) {
  volatile int *scratch = (volatile int *)0x80010200;
  scratch[0] = 42;
  scratch[1] = scratch[0] + 1;
  if (scratch[1] != 43) return 1;
  return 0;
}
