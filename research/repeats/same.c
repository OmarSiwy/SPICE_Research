// same.c: what it costs to find, among the transistors that are awake, those in one state: three volts to a box of 1 uV, a hash, a table.
//   cc -O2 -march=znver2 -o same same.c;  same <awake> <distinct states> <times>     `perf stat` at two counts of times gives a pass
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char **argv) {
    uint32_t n = atoi(argv[1]), states = atoi(argv[2]), times = atoi(argv[3]), room = 64; while (room < 2 * n) room *= 2;
    double *volts[3]; int64_t *key[3]; uint32_t *table = malloc(4 * room), *stands = malloc(4 * n), found = 0;
    for (int k = 0; k < 3; k++) { volts[k] = malloc(8 * n); key[k] = malloc(8 * n); for (uint32_t i = 0; i < n; i++) volts[k][i] = i < states ? drand48() * 1.2 : volts[k][i % states]; }
    for (uint32_t t = 0; t < times; t++) {
        memset(table, 0xff, 4 * room); found = 0;
        for (int k = 0; k < 3; k++) for (uint32_t i = 0; i < n; i++) key[k][i] = (int64_t)(int32_t)lrint(volts[k][i] * 1e6);
        for (uint32_t i = 0; i < n; i++) {
            uint64_t h = (uint64_t)key[0][i] * 0x9E3779B97F4A7C15ull ^ (uint64_t)key[1][i] * 0xbf58476d1ce4e5b9ull ^ (uint64_t)key[2][i] * 0x94d049bb133111ebull; h ^= h >> 32;
            uint32_t at = h & (room - 1), j;
            while ((j = table[at]) != ~0u && !(key[0][j] == key[0][i] && key[1][j] == key[1][i] && key[2][j] == key[2][i])) at = (at + 1) & (room - 1);
            if (j == ~0u) { table[at] = j = i; found++; }
            stands[i] = j;
        }
    }
    printf("%u awake, %u states, %u\n", n, found, stands[n - 1]);
}
