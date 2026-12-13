#include <cstdio>
#include "Vvpi_top.h"
#include "verilated_vpi.h"

int main() {
  Vvpi_top top;
  top.a = 12;
  top.eval();
  vpiHandle h = vpi_handle_by_name((PLI_BYTE8 *)"TOP.vpi_top.y", nullptr);
  s_vpi_value v;
  v.format = vpiIntVal;
  v.value.integer = -1;
  if (h) vpi_get_value(h, &v);
  printf("vpi_found=%d vpi_y=%d\n", h != nullptr, v.value.integer);
  return 0;
}
