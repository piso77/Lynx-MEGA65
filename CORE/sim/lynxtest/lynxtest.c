/* lynxtest.c: the test cartridge of Lynx for MEGA65 (P1), built with cc65 for its lynx
 * target (CORE/sim/lynxtest/build.sh), so it starts with the real boot ROM on the hardware
 * as well as with the stub boot ROM of the xsim bench.
 *
 * It tests the CPU, the Suzy math unit, a Suzy sprite (drawn by the TGI driver into page 1
 * and checked in RAM by the CPU), two Mikey timers (prescaler ratio), a timer interrupt
 * flag, an audio channel (square wave read back from its output register) and cartridge
 * reads across all 512 KB (the first bytes of blocks 16..255, all bytes of blocks 17 and
 * 255). Then it draws one band of 12 lines per result, from the top: overall, CPU, MATH,
 * SPRITE, TIMER, IRQ, AUDIO, CART; green = pass, red = fail. The tone stays on.
 */
#include <lynx.h>
#include <tgi.h>
#include <6502.h>
#include <peekpoke.h>
#include <string.h>

extern unsigned char cpu_test(void);
extern unsigned char cart_sig(void);
extern unsigned char __fastcall__ cart_full(unsigned char block);

#define C_BLACK 0
#define C_GREEN 1
#define C_RED   2
#define C_WHITE 3
#define C_BLUE  5

/* palette: 16 green bytes (0000GGGG), then 16 blue/red bytes (BBBBRRRR) */
static const unsigned char pal[32] = {
    0x00, 0x0F, 0x00, 0x0F, 0x00, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0x00, 0x00, 0x0F, 0xFF, 0x00, 0xF0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
};

#define SPRSYS   0xFC92
#define MATHD    0xFC52
#define MATHC    0xFC53
#define MATHB    0xFC54
#define MATHA    0xFC55
#define MATHP    0xFC56
#define MATHN    0xFC57
#define MATHH    0xFC60
#define MATHG    0xFC61
#define MATHF    0xFC62
#define MATHE    0xFC63
#define MATHM    0xFC6C
#define TIM5BKUP 0xFD14
#define TIM5CTLA 0xFD15
#define TIM5CNT  0xFD16
#define TIM5CTLB 0xFD17
#define AUD0VOL  0xFD20
#define AUD0FEED 0xFD21
#define AUD0OUT  0xFD22
#define AUD0SHFT 0xFD23
#define AUD0BKUP 0xFD24
#define AUD0CTLA 0xFD25
#define AUD0CTLB 0xFD27
#define MSTEREO  0xFD50
#define INTRST   0xFD80
#define INTSET   0xFD81

static unsigned long peek32(unsigned addr)
{
    return PEEK(addr) | ((unsigned)PEEK(addr + 1) << 8) |
           ((unsigned long)PEEK(addr + 2) << 16) | ((unsigned long)PEEK(addr + 3) << 24);
}

static void math_wait(void)
{
    while (PEEK(SPRSYS) & 0x80)
        ;
}

/* AB * CD = EFGH; the low byte of a pair first (it clears the high byte), A starts it */
static unsigned char mul_ok(unsigned a, unsigned b)
{
    POKE(MATHD, b & 0xFF);
    POKE(MATHC, b >> 8);
    POKE(MATHB, a & 0xFF);
    POKE(MATHA, a >> 8);
    math_wait();
    return peek32(MATHH) == (unsigned long)a * b;
}

/* EFGH / NP = ABCD remainder JKLM; E starts it */
static unsigned char div_ok(unsigned long n, unsigned d)
{
    POKE(MATHP, d & 0xFF);
    POKE(MATHN, d >> 8);
    POKE(MATHH, n & 0xFF);
    POKE(MATHG, (n >> 8) & 0xFF);
    POKE(MATHF, (n >> 16) & 0xFF);
    POKE(MATHE, n >> 24);
    math_wait();
    return peek32(MATHD) == n / d && peek32(MATHM) == n % d;
}

static unsigned char math_test(void)
{
    return mul_ok(1234, 5678) && mul_ok(0xFFFF, 0xFFFF) && mul_ok(0, 777) &&
           div_ok(1000000UL, 7) && div_ok(0xFFFFFFFFUL, 0xFFFF);
}

/* a 16 x 10 bar of colour 5 at (10, 20) on page 1 ($C038, 80 bytes per line, the left
 * pixel in the high nibble), on lines 18..31 cleared by the CPU */
static unsigned char sprite_test(void)
{
    unsigned char *line;
    unsigned char y, x, want;
    memset((unsigned char *)0xC038 + 18 * 80, 0, 14 * 80);
    tgi_setdrawpage(1);
    tgi_setcolor(C_BLUE);
    tgi_bar(10, 20, 25, 29);
    tgi_setdrawpage(0);
    for (y = 18; y < 32; ++y) {
        line = (unsigned char *)0xC038 + y * 80;
        for (x = 3; x < 15; ++x) {
            want = (y >= 20 && y <= 29 && x >= 5 && x <= 12) ? 0x55 : 0x00;
            if (line[x] != want)
                return 0;
        }
    }
    return 1;
}

/* timer 5 counts 200 ticks without reload; the loop count until "timer done" */
static unsigned timer_run(unsigned char clksel)
{
    unsigned n = 0;
    POKE(TIM5CTLA, 0);
    POKE(TIM5BKUP, 0);
    POKE(TIM5CNT, 199);
    POKE(TIM5CTLA, 0x48 | clksel);          /* reset done, count, clock */
    while (!(PEEK(TIM5CTLB) & 0x08))
        if (++n == 0)
            break;
    POKE(TIM5CTLA, 0);
    return n;
}

static unsigned char timer_test(void)
{
    unsigned t1 = timer_run(0);             /* 1 us: 200 us */
    unsigned t2 = timer_run(1);             /* 2 us: 400 us */
    return t1 > 4 && 2 * t2 > 3 * t1 && 2 * t2 < 5 * t1;
}

static unsigned char irq_test(void)
{
    unsigned n = 0;
    unsigned char set, cleared;
    SEI();
    POKE(INTRST, 0x20);
    POKE(TIM5CTLA, 0);
    POKE(TIM5BKUP, 0);
    POKE(TIM5CNT, 49);
    POKE(TIM5CTLA, 0x80 | 0x48);           /* interrupt enable, reset done, count, 1 us */
    while (!(PEEK(INTSET) & 0x20))
        if (++n == 0)
            break;
    set = PEEK(INTSET) & 0x20;
    POKE(TIM5CTLA, 0);
    POKE(INTRST, 0x20);
    cleared = !(PEEK(INTSET) & 0x20);
    CLI();
    return set && cleared;
}

/* channel 0: feedback from bit 0 only, so the output toggles between +vol and -vol at
 * every timer underflow (100 us) */
static unsigned char audio_test(void)
{
    unsigned char i, v, pos = 0, neg = 0;
    POKE(MSTEREO, 0);
    POKE(AUD0VOL, 0x40);
    POKE(AUD0FEED, 0x01);
    POKE(AUD0SHFT, 0x00);
    POKE(AUD0CTLB, 0x00);
    POKE(AUD0BKUP, 99);
    POKE(AUD0CTLA, 0x18);                   /* reload, count, 1 us */
    for (i = 0; i < 200; ++i) {
        v = PEEK(AUD0OUT);
        if (v == 0x40)
            ++pos;
        else if (v == 0xC0)
            ++neg;
    }
    return pos > 5 && neg > 5;
}

static unsigned char cart_test(void)
{
    return cart_sig() == 0 && cart_full(17) == 0 && cart_full(255) == 0;
}

void main(void)
{
    unsigned char r[8];
    unsigned char i;

    tgi_install(tgi_static_stddrv);
    tgi_init();
    CLI();
    while (tgi_busy())
        ;
    tgi_setpalette(pal);

    r[1] = cpu_test() == 0;
    r[2] = math_test();
    r[3] = sprite_test();
    r[4] = timer_test();
    r[5] = irq_test();
    r[6] = audio_test();
    r[7] = cart_test();
    r[0] = 1;
    for (i = 1; i < 8; ++i)
        r[0] &= r[i];

    /* not tgi_clear: the cc65 Lynx driver clears with pen 1 (green in this palette) */
    tgi_setcolor(C_BLACK);
    tgi_bar(0, 0, 159, 101);
    for (i = 0; i < 8; ++i) {
        tgi_setcolor(r[i] ? C_GREEN : C_RED);
        tgi_bar(0, i * 12, 159, i * 12 + 11);
    }
    tgi_updatedisplay();
    for (;;)
        ;
}
