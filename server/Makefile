# gs_tool —— 服务器端解密例程验证工具。
# 依赖 ../native 下的同源加密实现（与客户端完全一致）。
CC      ?= cc
CFLAGS  ?= -O2 -Wall
NATIVE  := ../native

gs_tool: gs_tool.c $(NATIVE)/gs_crypto.c $(NATIVE)/aes.c $(NATIVE)/sha256.c
	$(CC) $(CFLAGS) -I$(NATIVE) -o $@ gs_tool.c \
		$(NATIVE)/gs_crypto.c $(NATIVE)/aes.c $(NATIVE)/sha256.c

clean:
	rm -f gs_tool

.PHONY: clean
