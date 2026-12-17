program: main.o libcalc.a
	$(CC) main.o libcalc.a -o $@
libcalc.a: calc.o
	$(AR) rcs $@ $<
%.o: %.c
	$(CC) -MMD -MP -c $< -o $@
-include main.d calc.d
