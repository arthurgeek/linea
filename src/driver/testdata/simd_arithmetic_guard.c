#include <stdint.h>
#include <math.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>
#include <fcntl.h>
#if WORD_BITS == 8
typedef uint8_t Word;
#elif WORD_BITS == 16
typedef uint16_t Word;
#elif WORD_BITS == 32
typedef uint32_t Word;
#else
typedef uint64_t Word;
#endif
static Word numeric(double value) {
#if FLOAT_WORD
#if WORD_BITS == 32
    float actual = (float)value;
#else
    double actual = value;
#endif
    Word result; memcpy(&result,&actual,sizeof result); return result;
#else
    return (Word)value;
#endif
}
extern void test_add(void *, const void *, const void *, const void *);
extern void test_sub(void *, const void *, const void *, const void *);
extern void test_mul(void *, const void *, const void *, const void *);
extern void test_div(void *, const void *, const void *, const void *);
#if !FLOAT_WORD
extern void test_rem(void *, const void *, const void *, const void *);
#endif
typedef void (*Kernel)(void *, const void *, const void *, const void *);
typedef struct { unsigned char *map, *data; size_t page; } Region;
static Region guarded(size_t bytes) {
    long page = sysconf(_SC_PAGESIZE);
    if (page <= 0 || bytes >= (size_t)page) _Exit(90);
    unsigned char *map = mmap(NULL, (size_t)page * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (map == MAP_FAILED || mprotect(map + page, (size_t)page, PROT_NONE)) _Exit(91);
    return (Region){map, map + page - bytes, (size_t)page};
}
static void put(unsigned char *p, size_t index, Word value) { memcpy(p + index * sizeof(Word), &value, sizeof value); }
static Word get(const unsigned char *p, size_t index) { Word value; memcpy(&value, p + index * sizeof(Word), sizeof value); return value; }
#if FLOAT_WORD
static Word floating_reference(Word left, Word right, size_t op) {
#if WORD_BITS == 32
    float a,b; memcpy(&a,&left,sizeof a); memcpy(&b,&right,sizeof b);
    volatile float result;
    const Word nan = UINT32_C(0x7fc00000);
#else
    double a,b; memcpy(&a,&left,sizeof a); memcpy(&b,&right,sizeof b);
    volatile double result;
    const Word nan = UINT64_C(0x7ff8000000000000);
#endif
    switch (op) { case 0:result=a+b;break;case 1:result=a-b;break;case 2:result=a*b;break;default:result=a/b;break; }
    if (isnan(result)) return nan;
    Word bits; memcpy(&bits,(const void *)&result,sizeof bits); return bits;
}
#endif
#if SIGNED_WORD
static int failure_kind(Kernel kernel, unsigned char *destination, const unsigned char *a, const unsigned char *b, const char *expected) {
    int channel[2]; if (pipe(channel)) return 20;
    pid_t child = fork(); if (child < 0) { close(channel[0]); close(channel[1]); return 21; }
    if (child == 0) { if (dup2(channel[1],2) < 0) _Exit(94); close(channel[0]); close(channel[1]); kernel(destination,a,b,NULL); _Exit(95); }
    close(channel[1]); char text[1024]; size_t used=0; int failure=0;
    for (;;) { ssize_t got=read(channel[0],text+used,sizeof(text)-used-1); if (got < 0) { if (errno==EINTR) continue; failure=22; break; } if (!got) break; used+=(size_t)got; if (used==sizeof(text)-1) { failure=23; break; } }
    close(channel[0]); text[used]=0;
    int status; pid_t waited; do { waited=waitpid(child,&status,0); } while (waited<0 && errno==EINTR); if (waited!=child) return 24; if (failure) return failure; if (!WIFSIGNALED(status) || WTERMSIG(status)!=SIGABRT) return 24;
    return strncmp(text,expected,strlen(expected)) ? 25 : 0;
}
#endif
int main(void) {
    Region a = guarded(LANES * sizeof(Word)), b = guarded(LANES * sizeof(Word)), out = guarded(LANES * sizeof(Word));
    if ((uintptr_t)a.data % sizeof(Word) || !((uintptr_t)a.data % 16)) return 9;
    Kernel kernels[] = {test_add,test_sub,test_mul,test_div
#if !FLOAT_WORD
        ,test_rem
#endif
    };
    const Word expected[] = {numeric(5),numeric(1),numeric(6),numeric(FLOAT_WORD ? 1.5 : 1),numeric(1)};
    for (size_t op = 0; op < sizeof(kernels)/sizeof(kernels[0]); ++op) {
        for (size_t i = 0; i < LANES; ++i) { put(a.data,i,numeric(3)); put(b.data,i,numeric(2)); }
        memset(out.data, 0x55, LANES * sizeof(Word));
        kernels[op](out.data,a.data,b.data,NULL);
        for (size_t i = 0; i < LANES; ++i) if (get(out.data,i) != expected[op] || get(a.data,i) != numeric(3) || get(b.data,i) != numeric(2)) return 1;
        /* Exact and shifted outward ABI aliasing must retain input snapshots. */
        for (int shift = -1; shift <= 1; ++shift) {
            Word *shared = malloc((LANES + 2) * sizeof(Word));
            if (!shared) return 2;
            for (size_t i = 0; i < LANES + 2; ++i) shared[i] = numeric(3);
            Word *input = shared + 1, *destination = input + shift;
            kernels[op](destination,input,b.data,NULL);
            for (size_t i = 0; i < LANES; ++i) if (destination[i] != expected[op]) return 3;
            free(shared);
        }
    }
#if FLOAT_WORD
#if WORD_BITS == 32
    const Word special[] = {UINT32_C(0x7f812345),UINT32_C(0xff812346),UINT32_C(0x80000000),0,1,UINT32_C(0x7f800000),UINT32_C(0xff800000)};
#else
    const Word special[] = {UINT64_C(0x7ff0000000001234),UINT64_C(0xfff0000000001235),UINT64_C(0x8000000000000000),0,1,UINT64_C(0x7ff0000000000000),UINT64_C(0xfff0000000000000)};
#endif
    for (size_t i=0;i<LANES;++i) { put(a.data,i,special[i%7]);put(b.data,i,special[(i+2)%7]); }
    for (size_t op=0;op<4;++op) {
        kernels[op](out.data,a.data,b.data,NULL);
        for (size_t i=0;i<LANES;++i) {
            Word left=special[i%7],right=special[(i+2)%7];
            if (get(out.data,i)!=floating_reference(left,right,op) || get(a.data,i)!=left || get(b.data,i)!=right) return 10;
        }
    }
#endif
#if !FLOAT_WORD
    /* A last-lane overflow must not publish any earlier outward result. */
    unsigned char *published = mmap(NULL, out.page, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    if (published == MAP_FAILED) return 4;
    memset(published, 0x55, LANES * sizeof(Word));
    for (size_t i = 0; i < LANES; ++i) put(a.data,i,numeric(3));
    Word maximum = (Word)~(Word)0;
#if SIGNED_WORD
    maximum >>= 1;
#endif
    put(a.data,LANES-1,maximum);
    pid_t child = fork(); if (child < 0) return 5;
    if (child == 0) { int null = open("/dev/null",O_WRONLY); if (null < 0 || dup2(null,2) < 0) _Exit(92); close(null); test_add(published,a.data,b.data,NULL); _Exit(93); }
    int status; if (waitpid(child,&status,0) != child || !WIFSIGNALED(status) || WTERMSIG(status) != SIGABRT) return 6;
    for (size_t i = 0; i < LANES * sizeof(Word); ++i) if (published[i] != 0x55) return 7;
#if SIGNED_WORD
    if (LANES > 1) {
        for (size_t op = 3; op < sizeof(kernels)/sizeof(kernels[0]); ++op) {
            for (unsigned order = 0; order < 2; ++order) {
                memset(published,0x55,LANES*sizeof(Word));
                for (size_t i=0;i<LANES;++i) { put(a.data,i,numeric(3)); put(b.data,i,1); }
                size_t zero = order ? LANES-1 : 0, overflow = order ? 0 : LANES-1;
                put(b.data,zero,0); put(a.data,overflow,(Word)(maximum+1)); put(b.data,overflow,(Word)~(Word)0);
                int status = failure_kind(kernels[op],published,a.data,b.data,order ? "linea: integer overflow at " : "linea: division by zero at ");
                if (status) return status;
                for (size_t i=0;i<LANES*sizeof(Word);++i) if (published[i]!=0x55) return 26;
            }
        }
    }
#endif
    if (munmap(published,out.page)) return 8;
#endif
    if (munmap(a.map,a.page*2) || munmap(b.map,b.page*2) || munmap(out.map,out.page*2)) return 8;
    return 0;
}
