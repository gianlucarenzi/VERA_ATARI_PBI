/* iss_trace HEX N : run N instructions of the ISS and print the state before each (lockstep format) */
#include "qde_iss.h"
static qde_t q;
int main(int argc, char **argv)
{
    long n = atol(argv[2]), i;
    int k;
    qde_reset(&q);
    qde_load_hex(&q, argv[1]);
    for (i = 0; i < n; i++) {
        printf("%03x", q.pc);
        for (k = 0; k < 16; k++) printf(" %04x", q.r[k]);
        printf(" %d%d%d%d %04x\n", q.z, q.n, q.c, q.v, q.mh);
        if (i == n - 1) {       /* the testbench dumps the memory in the same clock: before the last instruction */
            for (k = 0; k < 512; k++) printf("dm%03x %04x\n", k, q.dm[k]);
            break;
        }
        if (qde_step(&q)) { fprintf(stderr, "stalled at %ld\n", i); return 1; }
    }
    return 0;
}
