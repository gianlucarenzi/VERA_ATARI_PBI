/* qd_demo.c - runs a command stream (the bytes a CPU writes to QD_FIFO) on the firmware of the bitstream and
 * writes the screen it leaves, as a PBM.  The engine is the instruction set simulator (qde_iss.h), which the
 * RTL equals in lockstep (test/run.sh core) and which the firmware tests use.
 *
 *   qd_demo fw.hex stream.bin out.pbm
 *
 * The simulator starts without the power-on desktop (its version register says so), so the stream made by
 * tools/qd_demo.py begins with the two commands that the reset routine of the real chip does by itself.
 * test/qd_demo.sh builds and runs it.
 */
#include "qde_iss.h"

static qde_t Q;

int main(int argc, char **argv)
{
    static uint8_t st[1 << 16];
    long n;
    FILE *f;

    if (argc != 4) { fprintf(stderr, "usage: qd_demo fw.hex stream.bin out.pbm\n"); return 2; }
    f = fopen(argv[2], "rb");
    if (!f) { perror(argv[2]); return 1; }
    n = (long)fread(st, 1, sizeof st, f);
    fclose(f);
    memset(vram, 0, sizeof(vram));
    qde_load_hex(&Q, argv[1]);
    qde_reset(&Q);
    qde_push_cmd(&Q, st, n);
    if (qde_run(&Q, 400000000L) < 0) { fprintf(stderr, "the firmware did not come back from the stream\n"); return 1; }
    f = fopen(argv[3], "wb");
    if (!f) { perror(argv[3]); return 1; }
    fprintf(f, "P4\n640 480\n");
    fwrite(vram, 1, 80 * 480, f);
    fclose(f);
    printf("%ld command bytes, %ld instructions, %ld blitter runs in all (with the power-on)\n", n, Q.instrs, Q.blits);
    return 0;
}
