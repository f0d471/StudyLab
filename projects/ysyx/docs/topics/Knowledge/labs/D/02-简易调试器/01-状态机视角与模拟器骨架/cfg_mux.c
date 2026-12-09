#include <stdio.h>

/* 目标：源码里不写条件编译指令，让一句代码按配置宏是否定义而保留或消失。
 * 与 NEMU include/macro.h 的 IFDEF / MUXDEF 同构的最小实现。
 * CONFIG_A、CONFIG_TRACE 来自配置系统生成的头文件 demo_conf.h；
 * 布尔选项打开时 kconfig 定义 CONFIG_xxx 为 1，关闭时完全不定义
 * （int 类选项生成取值宏，如 CONFIG_MBASE），所以两种情况都要能处理。
 */

#include "demo_conf.h"

/* 粘贴：__CAT_ 的参数紧挨 ##，不先展开；CAT 先展开参数再交给 __CAT_ 粘贴。 */
#define __CAT_(a, b) a##b
#define CAT(a, b) __CAT_(a, b)

/* 探针链，把"CONFIG_xxx 是否已定义"折叠成 1 或 0。
 * 单跳写法 _GET_2ND_ARG(CAT(_PROBE_, x), 0) 是错的：
 * 实参在收集之后才展开，展开结果里带出的逗号不会再切分本层实参，
 * 第二个形参永远只拿到末尾的字面 0。正确结构要过四跳：
 *   1. IS_DEFINED(x)：把 x 完全展开（已定义的 CONFIG_xxx 变成 1，
 *      未定义的原样保留）。
 *   2. ___IS_DEFINED(v)：v 与 __PLH_ 粘贴。已定义得 __PLH_1，
 *      未定义得一个不存在的 __PLH_CONFIG_xxx。
 *   3. ____IS_DEFINED(junk)：junk 先展开。__PLH_1 展开成 "0,"，
 *      逗号随替换进入本层替换列表，重新参与收集实参；
 *      不存在的记号原样留下。
 *   4. __TAKE_2ND：数逗号位置取 1 或 0。
 */
#define __PLH_1 0,
#define __TAKE_2ND(ignore, val, ...) val
#define ____IS_DEFINED(junk) __TAKE_2ND(junk 1, 0)
#define ___IS_DEFINED(v) ____IS_DEFINED(__PLH_##v)
#define IS_DEFINED(x) ___IS_DEFINED(x)

/* 按 1/0 选分支。 */
#define __DEF_1(...) __VA_ARGS__
#define __DEF_0(...)
#define IFDEF(cond, stmt) CAT(__DEF_, IS_DEFINED(cond))(stmt)

#define __MUX_1(a, b) a
#define __MUX_0(a, b) b
#define MUXDEF(cond, a, b) CAT(__MUX_, IS_DEFINED(cond))(a, b)

int main(void) {
  IFDEF(CONFIG_A, printf("CONFIG_A is on, this call is kept\n");)
  IFDEF(CONFIG_B, printf("CONFIG_B is on, this call is kept\n");)
  printf("trace option: %s\n", MUXDEF(CONFIG_TRACE, "ON", "OFF"));
  return 0;
}
