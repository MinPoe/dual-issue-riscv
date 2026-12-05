// minimal printf over UART
// supports %d, %u, %x, %s, %c, %%

#include "print.h"
#include <stdarg.h>

#define UART_TX_DATA (*(volatile unsigned *)0x90000000)
#define UART_TX_STAT (*(volatile unsigned *)0x90000004)

void putchar_uart(char c) {
  while (!(UART_TX_STAT & 1))
    ;
  UART_TX_DATA = (unsigned char)c;
}

void puts_uart(const char *s) {
  while (*s)
    putchar_uart(*s++);
}

void print_dec(int v) {
  char buf[12];
  int neg = 0;
  unsigned u;

  if (v < 0) {
    neg = 1;
    u = (unsigned)(-(v + 1)) + 1;
  } else {
    u = (unsigned)v;
  }

  int i = 0;
  do {
    buf[i++] = '0' + (u % 10);
    u /= 10;
  } while (u);

  if (neg) putchar_uart('-');
  while (i > 0)
    putchar_uart(buf[--i]);
}

static void print_unsigned(unsigned u) {
  char buf[11];
  int i = 0;
  do {
    buf[i++] = '0' + (u % 10);
    u /= 10;
  } while (u);
  while (i > 0)
    putchar_uart(buf[--i]);
}

void print_hex(unsigned v) {
  for (int i = 28; i >= 0; i -= 4) {
    int d = (v >> i) & 0xf;
    putchar_uart(d < 10 ? '0' + d : 'a' + d - 10);
  }
}

void printf_mini(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);

  while (*fmt) {
    if (*fmt != '%') {
      putchar_uart(*fmt++);
      continue;
    }
    fmt++;
    switch (*fmt) {
      case 'd': print_dec(va_arg(ap, int)); break;
      case 'u': print_unsigned(va_arg(ap, unsigned)); break;
      case 'x': print_hex(va_arg(ap, unsigned)); break;
      case 's': puts_uart(va_arg(ap, const char *)); break;
      case 'c': putchar_uart((char)va_arg(ap, int)); break;
      case '%': putchar_uart('%'); break;
      case '\0': goto done;
    }
    fmt++;
  }
done:
  va_end(ap);
}
