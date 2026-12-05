#ifndef PRINT_H
#define PRINT_H

void putchar_uart(char c);
void puts_uart(const char *s);
void print_dec(int v);
void print_hex(unsigned v);
void printf_mini(const char *fmt, ...);

#endif
