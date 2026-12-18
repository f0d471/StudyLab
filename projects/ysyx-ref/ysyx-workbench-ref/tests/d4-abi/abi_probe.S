.section .text
.globl abi_probe_call
.type abi_probe_call, @function

/* int32_t abi_probe_call(const int32_t *arr, int32_t n, int32_t factor, uint32_t *log_out)
 * log_out[0] = sp before call (16-byte aligned check)
 * log_out[1] = ra before call
 * log_out[2] = s0 sentinel preserved (0x12345678)
 * log_out[3] = s1 sentinel preserved (0x89abcdef)
 * log_out[4] = sp after return
 * log_out[5] = a0 return value
 */
abi_probe_call:
  addi sp, sp, -32
  sw   ra, 28(sp)
  sw   s0, 24(sp)
  sw   s1, 20(sp)
  sw   s2, 16(sp)

  mv   s2, a3
  li   s0, 0x12345678
  li   s1, 0x89abcdef

  sw   sp, 0(s2)
  sw   ra, 4(s2)

  call sum_and_scale

  sw   s0, 8(s2)
  sw   s1, 12(s2)
  sw   sp, 16(s2)
  sw   a0, 20(s2)

  lw   ra, 28(sp)
  lw   s0, 24(sp)
  lw   s1, 20(sp)
  lw   s2, 16(sp)
  addi sp, sp, 32
  ret

.size abi_probe_call, . - abi_probe_call
