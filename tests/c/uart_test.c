// test UART printf
#include "print.h"

int main(void) {
  puts_uart("hello from C!\n");
  printf_mini("dec: %d\n", 42);
  printf_mini("hex: 0x%x\n", 0xDEAD);
  printf_mini("neg: %d\n", -7);
  return 0;
}
