/*
 * gs_tool —— 服务器端 GSPK 解密例程验证工具。
 *
 * 与客户端共用同一份 native/gs_crypto.{c,h}（同源编译），证明解密逻辑
 * 在服务器侧可用，为后续 API 交互（请求签名等）打基础。
 *
 * 用法：
 *   gs_tool selftest                    原语自检（NIST/RFC 向量）
 *   gs_tool info     <pack.gspk>        打印 header（不触碰密文）
 *   gs_tool extract  <pack.gspk> <out>  解密 meta/全部 chunk，还原为 v1 明文包
 *
 * 构建见同目录 Makefile。交叉部署：将本目录与 ../native 拷到服务器执行 make。
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "gs_crypto.h"

/* ---- GSPK 字段（小端） ---- */

static uint16_t rd_u16(const uint8_t *p) {
    return (uint16_t)(p[0] | (p[1] << 8));
}
static uint32_t rd_u32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}
static uint64_t rd_u64(const uint8_t *p) {
    return (uint64_t)rd_u32(p) | ((uint64_t)rd_u32(p + 4) << 32);
}
static void wr_u32(uint8_t *p, uint32_t v) {
    p[0] = v & 0xFF; p[1] = (v >> 8) & 0xFF; p[2] = (v >> 16) & 0xFF; p[3] = (v >> 24) & 0xFF;
}
static void wr_u64(uint8_t *p, uint64_t v) {
    wr_u32(p, (uint32_t)v); wr_u32(p + 4, (uint32_t)(v >> 32));
}

static uint8_t *read_file(const char *path, size_t *out_len) {
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); return NULL; }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (n <= 0) { fclose(f); fprintf(stderr, "空文件: %s\n", path); return NULL; }
    uint8_t *buf = malloc((size_t)n);
    if (!buf) { fclose(f); return NULL; }
    if (fread(buf, 1, (size_t)n, f) != (size_t)n) {
        fclose(f); free(buf); fprintf(stderr, "读取失败: %s\n", path); return NULL;
    }
    fclose(f);
    *out_len = (size_t)n;
    return buf;
}

static int cmd_selftest(void) {
    printf("selftest=%d（1 = NIST/RFC 向量全部通过）\n", gsc_selftest());
    return gsc_selftest() ? 0 : 1;
}

static int cmd_info(const char *path) {
    size_t len;
    uint8_t *buf = read_file(path, &len);
    if (!buf) return 1;
    if (len < 48 || memcmp(buf, "GSPK", 4) != 0) {
        fprintf(stderr, "不是 GSPK 文件\n"); free(buf); return 1;
    }
    uint16_t version = rd_u16(buf + 4);
    uint16_t flags = rd_u16(buf + 6);
    printf("version=%u flags=0x%04x%s\n", version, flags,
           (flags & 1) ? " (encrypted)" : "");
    printf("items=%u collections=%u authors=%u chunks=%u chunkSize=%u\n",
           rd_u32(buf + 8), rd_u32(buf + 12), rd_u32(buf + 16),
           rd_u32(buf + 20), rd_u32(buf + 24));
    printf("metaUncompressed=%u metaCompressed=%u\n",
           rd_u32(buf + 28), rd_u32(buf + 32));
    printf("chunkTableOffset=%llu\n", (unsigned long long)rd_u64(buf + 36));
    if (version >= 2 && (flags & 1)) {
        printf("packSalt=");
        for (int i = 48; i < 64; i++) printf("%02x", buf[i]);
        printf("\n");
    }
    free(buf);
    return 0;
}

/* extract：v2 加密包 → v1 明文包。
 * 布局变化：头 64→48，meta blob 去掉 28 字节封装，每个 chunk 去掉 28 字节封装，
 * chunk 表全部偏移按新布局重算。 */
static int cmd_extract(const char *in_path, const char *out_path) {
    size_t in_len;
    uint8_t *in = read_file(in_path, &in_len);
    if (!in) return 1;
    if (in_len < 64 || memcmp(in, "GSPK", 4) != 0) {
        fprintf(stderr, "不是 GSPK 文件\n"); free(in); return 1;
    }
    const uint16_t version = rd_u16(in + 4);
    const uint16_t flags = rd_u16(in + 6);
    if (version < 2 || !(flags & 1)) {
        fprintf(stderr, "已是未加密包，无需 extract\n"); free(in); return 1;
    }
    const uint32_t chunkCount = rd_u32(in + 20);
    const uint32_t chunkSize = rd_u32(in + 24);
    const uint32_t metaComp = rd_u32(in + 32);
    const uint64_t tableOff = rd_u64(in + 36);
    const uint8_t *salt = in + 48;

    /* 1. 解密 meta blob。 */
    size_t metaBlobLen = (size_t)metaComp + GSC_OVERHEAD;
    if (64 + metaBlobLen > in_len) { fprintf(stderr, "meta 越界\n"); free(in); return 1; }
    uint8_t *metaCompBuf = malloc(metaComp ? metaComp : 1);
    if (!metaCompBuf) { free(in); return 1; }
    if (gsc_decrypt(salt, in + 64, (uint32_t)metaBlobLen, metaCompBuf) != 0) {
        fprintf(stderr, "meta 解密失败（密钥不符或文件损坏）\n");
        free(metaCompBuf); free(in); return 1;
    }

    /* 2. 逐 chunk 解密，同时构建 v1 输出。 */
    const uint64_t newTableOff = 48 + metaComp;
    const size_t tableBytes = (size_t)chunkCount * 8;
    /* v1 chunk 尺寸 = 8 + compLen；先扫一遍校验偏移合法性。 */
    for (uint32_t c = 0; c < chunkCount; c++) {
        const uint64_t off = rd_u64(in + tableOff + (size_t)c * 8);
        if (off + 8 > in_len) { fprintf(stderr, "chunk %u 越界\n", c); free(metaCompBuf); free(in); return 1; }
    }
    FILE *out = fopen(out_path, "wb");
    if (!out) { perror(out_path); free(metaCompBuf); free(in); return 1; }

    uint8_t header48[48];
    memcpy(header48, in, 44);           /* 0..43 字段同布局 */
    wr_u32(header48 + 44, 0);           /* reserved */
    header48[4] = 1; header48[5] = 0;   /* version = 1 */
    header48[6] = 0; header48[7] = 0;   /* flags = 0（未加密） */
    wr_u64(header48 + 36, newTableOff);
    fwrite(header48, 1, 48, out);
    fwrite(metaCompBuf, 1, metaComp, out);

    /* chunk 表先占位，写完 chunk 后回填。 */
    uint8_t *table = calloc(tableBytes ? tableBytes : 1, 1);
    if (!table) { fclose(out); free(metaCompBuf); free(in); return 1; }
    fwrite(table, 1, tableBytes, out);

    uint8_t *ct = NULL, *pt = NULL;
    size_t ctCap = 0, ptCap = 0;
    uint64_t cursor = newTableOff + tableBytes;
    for (uint32_t c = 0; c < chunkCount; c++) {
        const uint64_t off = rd_u64(in + tableOff + (size_t)c * 8);
        const uint32_t blobLen = rd_u32(in + off);      /* = compLen + 28 */
        const uint32_t uncompLen = rd_u32(in + off + 4);
        if (blobLen <= GSC_OVERHEAD || off + 8 + blobLen > in_len) {
            fprintf(stderr, "chunk %u 布局非法\n", c); goto fail;
        }
        const uint32_t compLen = blobLen - GSC_OVERHEAD;
        if ((size_t)blobLen > ctCap) { ctCap = blobLen; ct = realloc(ct, ctCap); }
        if ((size_t)compLen > ptCap) { ptCap = compLen; pt = realloc(pt, ptCap); }
        if (!ct || !pt) { fprintf(stderr, "内存不足\n"); goto fail; }
        memcpy(ct, in + off + 8, blobLen);
        if (gsc_decrypt(salt, ct, blobLen, pt) != 0) {
            fprintf(stderr, "chunk %u 解密失败\n", c); goto fail;
        }
        wr_u64(table + (size_t)c * 8, cursor);
        uint8_t ch[8];
        wr_u32(ch, compLen);
        wr_u32(ch + 4, uncompLen);
        fwrite(ch, 1, 8, out);
        fwrite(pt, 1, compLen, out);
        cursor += 8 + compLen;
        (void)chunkSize;
    }
    fseek(out, (long)newTableOff, SEEK_SET);
    fwrite(table, 1, tableBytes, out);
    fclose(out);
    free(table); free(ct); free(pt); free(metaCompBuf); free(in);
    printf("已写出 %s（未加密 v1 包）\n", out_path);
    return 0;

fail:
    fclose(out);
    remove(out_path);
    free(table); free(ct); free(pt); free(metaCompBuf); free(in);
    return 1;
}

int main(int argc, char **argv) {
    if (argc >= 2 && strcmp(argv[1], "selftest") == 0) return cmd_selftest();
    if (argc >= 3 && strcmp(argv[1], "info") == 0) return cmd_info(argv[2]);
    if (argc >= 4 && strcmp(argv[1], "extract") == 0) return cmd_extract(argv[2], argv[3]);
    fprintf(stderr,
            "用法:\n"
            "  %s selftest\n"
            "  %s info    <pack.gspk>\n"
            "  %s extract <pack.gspk> <out.v1.gspk>\n",
            argv[0], argv[0], argv[0]);
    return 2;
}
