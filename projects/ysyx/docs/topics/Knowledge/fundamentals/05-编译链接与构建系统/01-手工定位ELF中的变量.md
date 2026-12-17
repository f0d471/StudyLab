# 01 手工定位ELF中的变量

[实验目录](../../labs/fundamentals/05-编译链接与构建系统/01-手工定位ELF中的变量/)　从 YSYX 沙箱进入该目录。先按文中单条命令观察，再用 `bash check.sh` 复查。命令的生成物留在 `build/`。

`nm` 告诉你 total 的地址。若把这个数直接当作文件偏移交给十六进制编辑器，往往会跳出文件末尾。还有一个更奇怪的对象，程序能读它的最后一字节，但整个文件可能比这个对象还短。要解释两者，只需拆开同一张装载表。

## 1 两个对象与三套坐标

```c
int total = 42;
unsigned char spare[16384];
```

`spare` 具有静态存储期，未给显式初值，元素初始为零。先看两者在磁盘上可能占了多大空间。

```bash
bash check.sh
cd build
nm -S map | grep -E ' (total|spare)$'
readelf -SW map | grep -E 'data|bss'
readelf -lW map
cat report run
```

符号表中 total 的值，在本例最终链接的非 PIE 可执行文件里，是它的虚拟地址。节表中 .data 的 Offset 是文件中的位置，Address 是节映射时的地址。程序头表中每一行 LOAD 则告诉加载器从文件的哪个区间建立哪个虚拟地址区间。先在 readelf 输出下方找到 Section to Segment mapping，看看 .data 和 .bss 是否同属一个 LOAD。一个段可以容纳多个节，段需要覆盖的地址范围也可以包含对齐空隙。

| 对象 | 起点 | 长度 | 用途 |
| --- | --- | --- | --- |
| 文件中的段内容 | p_offset | p_filesz | 从文件获得初值 |
| 内存中的装载段 | p_vaddr | p_memsz | 程序可见的虚拟地址范围 |
| 进程中的具体映射 | 装载偏移加 p_vaddr | 受页面粒度影响 | 内核运行时管理 |

最后一行不要反过来当成 ELF 精确边界。内核按页映射时可能多覆盖页内字节，文件格式规定的零填充范围仍由段头确定。

## 2 从地址减回文件偏移

取一个链接时虚拟地址 V。若它属于某个 PT_LOAD，令 `d = V - p_vaddr`。检查顺序如下。

1. `d < 0` 或 `d >= p_memsz`，这个段不覆盖该字节。
2. `0 <= d < p_filesz`，对应的文件偏移为 `p_offset + d`。
3. `p_filesz <= d < p_memsz`，装入时应得到零。即使按同样的加法算出来的偏移恰好在文件内，那里的字节也可能属于别的结构。

手算一个虚拟例子。段的 p_offset 为 `0x2e00`，p_vaddr 为 `0x403e00`，p_filesz 为 `0x220`，p_memsz 为 `0x4220`。若 total 在 `0x404018`，段内距离是 `0x218`，它占 `0x218..0x21b`，四字节全落在文件部分。加回文件起点得到 `0x3018`。若另一个地址是 `0x404020`，距离为 `0x220`，正好是文件部分结束后的第一个字节。这里应该得到零。

把本机 report 第一行的真实地址代入同一算法，再读出四个字节。

```bash
read -r name address base off filesz memsz < report
pos=$((off + address - base))
od -An -tx1 -N4 -j "$pos" map
```

看到 `2a 00 00 00`。在本机 int 宽四字节且为小端，首字节 0x2a 就是 42。换成 `int total = 0;`，编译器很可能把它放进 .bss，仍可以在进程中取得地址。此时有意使“从文件查到四个字节”的原判据失败，正好检查自己有没有把存储期和初值存放位置混淆。

## 3 为什么 spare 的末尾没有文件字节

用 `nm` 找到 spare 起点，再加 16383。数组从 0 编号，16384 已经是尾后。locate.py 在 `report` 中独立记录该地址所在 LOAD 的两个长度。将它代入第三种情况，即得到 `spare zero`。这是装载语义。程序随后给这一页写入数据，也无需反向改动磁盘中的可执行文件。

在节表中，.bss 常见类型为 SHT_NOBITS。它有大小并参与地址安排，却不需要文件携带一整段零。假如程序包含一个 64 MiB 的静态工作区，文件可以保持很小。程序的虚拟地址范围、文件体积和实际常驻物理页是三个独立量。要知道哪些页面真正驻留，需要另外观察操作系统内存统计，readelf 无法直接给出。

## 4 不用 readelf，怎样自己读段头

打开 locate.py。前四个字节检查 ELF 魔数，之后检查 class=2 和 data=1，这两项把本例限定为 ELF64 小端。ELF 头偏移 32 的八字节给出 e_phoff，偏移 54 与 56 的两个半字分别给出 e_phentsize 和 e_phnum。第 i 项从 `e_phoff + i * e_phentsize` 开始。

```python
kind, flags, off, start, phys, filesz, memsz, align = struct.unpack_from(
    "<IIQQQQQQ", data, phoff + i * size)
```

两个四字节字段之后是六个八字节字段。把每项打印出来，逐个与 `readelf -lW` 比较。脚本只借助 nm 获取待查符号的地址，段表解析由 Python 直接读取文件完成。对比两套表示，可以抓到“偏移量以段起点还是文件起点为基准”这种常见错误。

实验只针对自己刚生成的普通 ELF。若要处理任意文件，还要考虑截断、扩展编号、表项尺寸、区间溢出、段重叠、跨边界对象以及权限。尤其不能把 ELF64 的读取格式照搬到 ELF32，后者的 p_flags 字段位置也不同。换成 PIE 时，要先从进程地址减去对应文件的装载偏移，才能进入第二节的运算。

## 5 依据

[ELF gABI 文件头](https://gabi.xinuos.com/elf/02-eheader.html)、[程序装载](https://gabi.xinuos.com/elf/07-pheader.html) §7.1 的 Program Header 与 PT_LOAD，[GNU readelf](https://sourceware.org/binutils/docs/binutils/readelf.html)。本实验只处理已知布局样本，段尾分类、运行时初值与文件字节分别校验。
