/* qde_iss.h - instruction set simulator of the QDE plus the system around it (command FIFO, result
 * FIFO, VRAM unit, blitter window).  It is the functional specification of the engine: the HDL
 * (src/qde_core.v) must retire the same instructions with the same results, and the firmware runs on
 * this model long before it runs on the RTL.  No timing: one instruction per step.
 */
#ifndef QDE_ISS_H
#define QDE_ISS_H
#include "blit_core.h"

#define PM_SIZE 4096
#define DM_SIZE 512

typedef struct {
    uint16_t pm[PM_SIZE], dm[DM_SIZE];
    uint16_t r[16], pc, mh, stk[8];
    int sp;
    int z, n, c, v;
    /* system */
    uint8_t cmd[1 << 20];                 /* the command stream the CPU has written */
    long cmd_rd, cmd_wr;
    uint8_t res[1 << 16];                 /* results the engine has put */
    long res_rd, res_wr;
    long va; int vinc;                    /* VRAM unit */
    long sa, sn;                          /* the stream: while sn > 0 GETB/GETC read the VRAM at sa (qde_sys.v) */
    long ra, rn, rlim; int rec, rov;      /* the record: the bytes taken from the FIFO are also written at ra while rec, at most rlim; rov: one did not fit */
    int bidx;                             /* blitter window index */
    int irq;                              /* ISR bit 3 raised */
    int cur[8];                           /* CURX CURY CURP CURC COL0 COL1 */
    uint16_t scan;
    long instrs;
    long blits;                           /* blitter runs (BGO) */
    long dir_bad;                         /* copies that ran in the wrong direction (see BGO) */
    uint32_t hits[PM_SIZE];               /* executions per program address (coverage of the firmware) */
    int stalled;                          /* last step stalled on an empty FIFO */
} qde_t;

#define FLAGS_NZ(q, x) do { (q)->z = ((x) & 0xFFFF) == 0; (q)->n = ((x) >> 15) & 1; } while (0)

static int qde_cond(const qde_t *q, int cc)
{
    switch (cc) {
    case 0: return 1;
    case 1: return q->z;
    case 2: return !q->z;
    case 3: return q->c;
    case 4: return !q->c;
    case 5: return q->n;
    case 6: return !q->n;
    case 7: return q->v;
    case 8: return !q->v;
    case 9: return q->c && !q->z;
    case 10: return !q->c || q->z;
    case 11: return q->n == q->v;
    case 12: return q->n != q->v;
    case 13: return !q->z && q->n == q->v;
    case 14: return q->z || q->n != q->v;
    default: return 0;
    }
}

static void qde_reset(qde_t *q)      /* registers, data memory and I/O state; the program memory and the FIFO buffers stay */
{
    memset(q->dm, 0, sizeof q->dm);
    memset(q->r, 0, sizeof q->r);
    memset(q->stk, 0, sizeof q->stk);
    q->pc = q->mh = 0;
    q->sp = q->z = q->n = q->c = q->v = 0;
    q->cmd_rd = q->cmd_wr = q->res_rd = q->res_wr = 0;
    q->va = 0; q->vinc = 0; q->bidx = 0; q->irq = 0;
    q->sa = q->sn = q->ra = q->rn = q->rlim = 0; q->rec = q->rov = 0;
    memset(q->cur, 0, sizeof q->cur);
    q->scan = 0; q->instrs = 0; q->blits = 0; q->dir_bad = 0; q->stalled = 0;
}

__attribute__((unused)) static void qde_push_cmd(qde_t *q, const uint8_t *p, long n)
{
    memcpy(q->cmd + q->cmd_wr, p, n);
    q->cmd_wr += n;
}

static int qde_pop_cmd(qde_t *q)
{
    if (q->cmd_rd >= q->cmd_wr) return -1;
    return q->cmd[q->cmd_rd++];
}

static void qde_add(qde_t *q, uint16_t a, uint16_t b, int cin, uint16_t *res)
{
    uint32_t s = (uint32_t)a + b + cin;
    *res = (uint16_t)s;
    q->c = s >> 16;
    q->v = ((~(a ^ b) & (a ^ s)) >> 15) & 1;
    FLAGS_NZ(q, *res);
}

static void qde_sub(qde_t *q, uint16_t a, uint16_t b, int cin, uint16_t *res) /* a + ~b + cin */
{
    uint16_t nb = ~b;
    uint32_t s = (uint32_t)a + nb + cin;
    *res = (uint16_t)s;
    q->c = s >> 16;
    q->v = ((~(a ^ nb) & (a ^ s)) >> 15) & 1;
    FLAGS_NZ(q, *res);
}

static void qde_blt_write(qde_t *q, int val)
{
    int idx = q->bidx & 63;
    if (idx <= 0x16) rf_list_write(idx, val & 255);
    q->bidx = (q->bidx + 1) & 63;
}

/* One instruction.  Returns 1 when it did not retire (GETB on an empty FIFO). */
static int qde_step(qde_t *q)
{
    uint16_t ir = q->pm[q->pc & (PM_SIZE - 1)];
    int op = ir >> 12, rd = (ir >> 8) & 15, ra = (ir >> 4) & 15, fn = ir & 15, i8 = ir & 255;
    uint16_t a, b, res = 0, npc = (q->pc + 1) & (PM_SIZE - 1);
    int wr = 0;

    q->stalled = 0;
    q->hits[q->pc & (PM_SIZE - 1)]++;
    a = q->r[rd];
    b = q->r[ra];
    switch (op) {
    case 0:
        switch (fn) {
        case 0: res = b; wr = 1; break;
        case 1: qde_add(q, a, b, 0, &res); wr = 1; break;
        case 2: qde_add(q, a, b, q->c, &res); wr = 1; break;
        case 3: qde_sub(q, a, b, 1, &res); wr = 1; break;
        case 4: qde_sub(q, a, b, q->c, &res); wr = 1; break;
        case 5: res = a & b; FLAGS_NZ(q, res); wr = 1; break;
        case 6: res = a | b; FLAGS_NZ(q, res); wr = 1; break;
        case 7: res = a ^ b; FLAGS_NZ(q, res); wr = 1; break;
        case 8: qde_sub(q, a, b, 1, &res); break;
        case 9: res = a & b; FLAGS_NZ(q, res); break;
        case 10: res = (int16_t)a < (int16_t)b ? a : b; FLAGS_NZ(q, res); wr = 1; break;
        case 11: res = (int16_t)a > (int16_t)b ? a : b; FLAGS_NZ(q, res); wr = 1; break;
        case 12: { uint32_t p = (uint32_t)a * b; res = (uint16_t)p; q->mh = p >> 16; wr = 1; break; }
        case 13: res = q->mh; wr = 1; break;
        case 14: qde_sub(q, 0, b, 1, &res); wr = 1; break;
        case 15: res = ~b; FLAGS_NZ(q, res); wr = 1; break;
        }
        break;
    case 1: {
        int cnt = ra;               /* the register forms use the low 4 bits of the register */
        switch (fn) {
        case 0: case 1: case 2: {
            cnt = b & 15;
            res = a;
            if (cnt) {
                if (fn == 0) { q->c = (a >> (16 - cnt)) & 1; res = a << cnt; }
                else if (fn == 1) { q->c = (a >> (cnt - 1)) & 1; res = a >> cnt; }
                else { q->c = (a >> (cnt - 1)) & 1; res = (uint16_t)((int16_t)a >> cnt); }
            }
            FLAGS_NZ(q, res); wr = 1; break;
        }
        case 4: case 5: case 6:
            res = a;
            if (cnt) {
                if (fn == 4) { q->c = (a >> (16 - cnt)) & 1; res = a << cnt; }
                else if (fn == 5) { q->c = (a >> (cnt - 1)) & 1; res = a >> cnt; }
                else { q->c = (a >> (cnt - 1)) & 1; res = (uint16_t)((int16_t)a >> cnt); }
            }
            FLAGS_NZ(q, res); wr = 1; break;
        case 7: res = (a << 8) | (a >> 8); wr = 1; break;
        case 8: res = (uint16_t)(int16_t)(int8_t)(a & 255); FLAGS_NZ(q, res); wr = 1; break;
        case 9: res = a & 255; FLAGS_NZ(q, res); wr = 1; break;
        case 10: res = (a >> 1) | (q->c << 15); q->c = a & 1; FLAGS_NZ(q, res); wr = 1; break;
        case 11: res = (a << 1) | q->c; q->c = a >> 15; FLAGS_NZ(q, res); wr = 1; break;
        default: break;
        }
        break;
    }
    case 2: res = i8; wr = 1; break;
    case 3: res = (i8 << 8) | (a & 255); wr = 1; break;
    case 4: qde_add(q, a, (uint16_t)(int16_t)(int8_t)i8, 0, &res); wr = 1; break;
    case 5: qde_sub(q, a, (uint16_t)(int16_t)(int8_t)i8, 1, &res); break;
    case 6: res = a & i8; FLAGS_NZ(q, res); wr = 1; break;
    case 7: res = q->dm[(b + fn) & (DM_SIZE - 1)]; wr = 1; break;
    case 8: q->dm[(b + fn) & (DM_SIZE - 1)] = a; break;
    case 9: if (qde_cond(q, rd)) npc = (q->pc + 1 + (int8_t)i8) & (PM_SIZE - 1); break;
    case 10: npc = ir & 0xFFF; break;
    case 11: q->stk[q->sp & 7] = npc; q->sp = (q->sp + 1) & 7; npc = ir & 0xFFF; break;
    case 12: {
        int out = (ir >> 7) & 1, wide = (ir >> 6) & 1, port = ir & 63;
        if (!out) {
            switch (port) {
            case 0: case 1: {
                int x, y = 0;
                if (q->sn > 0) {                          /* from the VRAM (a list) */
                    x = vram[q->sa++ & (VRAM_SIZE - 1)]; if (q->sn > 0) q->sn--;
                    if (wide) { y = vram[q->sa++ & (VRAM_SIZE - 1)]; if (q->sn > 0) q->sn--; }
                    res = x | y << 8; wr = 1; break;
                }
                x = qde_pop_cmd(q);
                if (x < 0) { q->stalled = 1; return 1; }
                if (wide) {
                    if (q->cmd_rd >= q->cmd_wr) { q->cmd_rd--; q->stalled = 1; return 1; }
                    y = qde_pop_cmd(q);
                }
                if (q->rec) {                             /* the record */
                    if (q->rn >= q->rlim) { q->rec = 0; q->rov = 1; }
                    else { vram[q->ra++ & (VRAM_SIZE - 1)] = x; q->rn = (q->rn + 1) & 0xFFFF; }
                }
                if (q->rec && wide) {
                    if (q->rn >= q->rlim) { q->rec = 0; q->rov = 1; }
                    else { vram[q->ra++ & (VRAM_SIZE - 1)] = y; q->rn = (q->rn + 1) & 0xFFFF; }
                }
                res = x | y << 8; wr = 1; break;
            }
            case 2: res = q->cmd_wr - q->cmd_rd > 1023 ? 1023 : q->cmd_wr - q->cmd_rd; wr = 1; break;
            case 3: res = vram[q->va & (VRAM_SIZE - 1)]; q->va += q->vinc; wr = 1; break;
            case 4: res = 0; wr = 1; break;                     /* the model blitter is never busy */
            case 5: res = q->scan; wr = 1; break;
            case 6: res = 0x8001; wr = 1; break;               /* bit 15: no power-on desktop (the test compares whole VRAMs) */
            case 7: res = q->rov ? 1 : (q->rn & 0xFFFF); wr = 1; break;
            default: res = 0; wr = 1; break;
            }
        } else {
            switch (port) {
            case 0: q->res[q->res_wr++] = a; if (wide) q->res[q->res_wr++] = a >> 8; break;
            case 1: q->va = (q->va & 0x10000) | a; break;
            case 2: q->va = (q->va & 0xFFFF) | (long)(a & 1) << 16;
                    q->vinc = ((a >> 1) & 3) == 0 ? 0 : ((a >> 1) & 3) == 1 ? 1 : ((a >> 1) & 3) == 2 ? -1 : 2; break;
            case 3: vram[q->va & (VRAM_SIZE - 1)] = a; q->va += q->vinc; break;
            case 4: q->bidx = a & 63; break;
            case 5: qde_blt_write(q, a & 255); if (wide) qde_blt_write(q, a >> 8); break;
            case 6: if (a & 1) {
                blit_t bb;
                rf_to_blit(&bb);
                if (!bb.line && bb.smode >= 2) {      /* a copy: it must run backwards exactly when its first row starts after the source's */
                    long dt = bb.dst + (bb.rev ? (long)bb.hm1 * bb.dpitch : 0), st = bb.src + (bb.rev ? (long)bb.hm1 * bb.spitch : 0);
                    if (((dt * 8 + bb.dbit) > (st * 8 + bb.sbit)) != bb.rev) q->dir_bad++;
                }
                model_exec(&bb); q->blits++;
            } break;
            case 7: q->irq = 1; break;
            case 16: q->sa = (q->sa & 0x10000) | (a & 0xFFFF); break;
            case 17: q->sa = (q->sa & 0xFFFF) | (long)(a & 1) << 16; break;
            case 18: q->sn = a & 0xFFFF; break;
            case 19: q->ra = (q->ra & 0x10000) | (a & 0xFFFF); q->rn = 0; q->rov = 0; break;
            case 20: q->ra = (q->ra & 0xFFFF) | (long)(a & 1) << 16; q->rec = (a >> 1) & 1; break;
            case 21: q->rlim = a & 0xFFFF; break;
            case 8: case 9: case 10: case 11: case 12: case 13: case 14: case 15: q->cur[port - 8] = a; break;
            default: break;
            }
        }
        break;
    }
    case 13:
        switch (fn) {
        case 0: q->sp = (q->sp - 1) & 7; npc = q->stk[q->sp]; break;
        case 1: npc = b & 0xFFF; break;
        case 2: res = q->pm[b & (PM_SIZE - 1)]; wr = 1; break;
        case 3: q->stk[q->sp & 7] = npc; q->sp = (q->sp + 1) & 7; npc = b & 0xFFF; break;
        default: break;
        }
        break;
    case 14: res = q->dm[i8]; wr = 1; break;
    case 15: q->dm[i8] = a; break;
    }
    if (wr) q->r[rd] = res;
    q->pc = npc;
    q->instrs++;
    return 0;
}

/* run until the engine waits for a command (empty FIFO at GETB) or max instructions */
__attribute__((unused)) static long qde_run(qde_t *q, long max)
{
    long n = 0;
    while (n < max) {
        if (qde_step(q)) return n;
        n++;
    }
    return -1;
}

static void qde_load_hex(qde_t *q, const char *path)
{
    FILE *f = fopen(path, "r");
    unsigned v;
    int i = 0;
    if (!f) { perror(path); exit(1); }
    while (i < PM_SIZE && fscanf(f, "%x", &v) == 1) q->pm[i++] = v;
    fclose(f);
}

#endif
