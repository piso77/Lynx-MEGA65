/*
 * frametag.c: the frame tag cartridge of the xsim bench (CORE/sim/tb_lynx.sv, +tags);
 * simulation only. build.sh builds one cartridge per Lynx frame rate: frametag60.lnx (cc65's
 * "60 Hz", 59.90 Hz), frametag75.lnx (74.99 Hz, the boot ROM's rate) and frametag50.lnx
 * (50.13 Hz).
 *
 * The screen is pen 0 everywhere except a white L in the top-left corner (Lynx lines 0..3 of
 * columns 0..39, and lines 0..23 of columns 0..3), which shows the orientation. In every
 * vertical blank (Mikey timer 2 at line count 103: the display DMA starts the first line at
 * count 101) the program writes the frame number n into the palette entry of pen 0: red =
 * 8 | (n & 7) (never black), blue = (n >> 3) & 15, green = (n >> 7) & 7 (white has green 15).
 * So each Lynx frame has one colour, and the bench can tell which Lynx frame every line of an
 * output frame comes from: a tear, a repeated frame or a dropped one.
 */
#include <lynx.h>
#include <tgi.h>
#include <6502.h>
#include <peekpoke.h>

#ifndef RATE
#define RATE 60
#endif

#define TIM2CNT  0xFD0A
#define GREEN0   0xFDA0
#define BLUERED0 0xFDB0

/* palette: 16 green bytes (0000GGGG), then 16 blue/red bytes (BBBBRRRR); pen 15 white */
static const unsigned char pal[32] = {
    0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x0F,
    0x08, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF
};

void main(void)
{
    unsigned n = 0;

    tgi_install(tgi_static_stddrv);
    tgi_init();
    CLI();
    while (tgi_busy())
        ;
    tgi_setpalette(pal);
    tgi_setframerate(RATE);
    tgi_setcolor(0);
    tgi_bar(0, 0, 159, 101);
    tgi_setcolor(15);
    tgi_bar(0, 0, 39, 3);
    tgi_bar(0, 0, 3, 23);
    tgi_updatedisplay();
    while (tgi_busy())
        ;
    for (;;) {
        while (PEEK(TIM2CNT) != 103)
            ;
        ++n;
        POKE(GREEN0, (n >> 7) & 7);
        POKE(BLUERED0, (((n >> 3) & 15) << 4) | 8 | (n & 7));
        while (PEEK(TIM2CNT) == 103)
            ;
    }
}
