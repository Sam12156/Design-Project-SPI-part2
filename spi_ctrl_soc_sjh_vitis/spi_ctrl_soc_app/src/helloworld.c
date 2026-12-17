#include <stdio.h>
#include "platform.h"
#include "xil_printf.h"
#include "xil_io.h"
#include "xil_types.h"
#include "sleep.h"


#define STUDENT_NAME        "Sammy Hamed"

// SPI Controller register map
#define SPI_CTRL_BASE       0x43C00000
#define FPGA_REV_REG        0x00
#define SW_RST_REG          0x04
#define SPI_CTRL_REG        0x08
#define SPI_STATUS_REG      0x0C
#define SPI_TX_REG          0x10
#define SPI_RX_REG          0x14
#define SPI_CLK_DIV_REG     0x18

// Register bit fields
#define SW_RST_BIT          0x1u    // SW_RST_REG[0]
#define CTRL_START_BIT      0x1u    // SPI_CTRL_REG[0]
#define CTRL_SPI_EN_BIT     0x2u    // SPI_CTRL_REG[1]
#define STATUS_BUSY_BIT     0x1u    // SPI_STATUS_REG[0]
#define STATUS_DONE_BIT     0x2u    // SPI_STATUS_REG[1]

// Clocking
#define SYS_CLK_HZ          50000000u   // FCLK_CLK0
#define CLK_DIV_MIN         0x06u       // 3.57 MHz
#define CLK_DIV_MAX         0x18u       // 1.00 MHz
#define CLK_DIV_DEFAULT     0x18u       // 1 MHz at startup

#define POLL_TIMEOUT        100000u

#define NUM_SAMPLES         16
#define SAMPLE_DELAY_US     100000u     // ~100 ms between reads

// Register access
static inline void spi_write(u32 offset, u32 value)
{
    Xil_Out32(SPI_CTRL_BASE + offset, value);
}

static inline u32 spi_read(u32 offset)
{
    return Xil_In32(SPI_CTRL_BASE + offset);
}

// 8-bit ADC result is in RX_DATA[12:5]
static inline u32 light_level(u32 rx)
{
    return (rx >> 5) & 0xFFu;
}

//SCLK = 50 MHz / (2 * (CLK_DIV + 1)), printed as X.XXX MHz
static void print_sclk(u32 clk_div)
{
    u32 hz  = SYS_CLK_HZ / (2u * (clk_div + 1u));
    u32 mhz = hz / 1000000u;
    u32 frac = (hz % 1000000u) / 1000u;    // 3 decimal places
    xil_printf("%d.%03d MHz (%d Hz)", mhz, frac, hz);
}


static int spi_single_read(u32 *rx, u32 *polls_out)
{
    u32 status;
    u32 ctrl;
    u32 polls = 0;

    (void)spi_read(SPI_STATUS_REG);            /* clear any stale DONE */

    spi_write(SPI_TX_REG, 0x0000);             /* ALS ignores MOSI */
    ctrl = spi_read(SPI_CTRL_REG) & CTRL_SPI_EN_BIT;   /* keep SPI_EN as-is */
    spi_write(SPI_CTRL_REG, ctrl | CTRL_START_BIT);

    do {
        status = spi_read(SPI_STATUS_REG);
        polls++;
        if (!(status & STATUS_BUSY_BIT) && (status & STATUS_DONE_BIT)) {
            *rx = spi_read(SPI_RX_REG) & 0xFFFFu;
            if (polls_out) *polls_out = polls;
            return 1;
        }
    } while (polls < POLL_TIMEOUT);

    if (polls_out) *polls_out = polls;
    return 0;
}

// Menu commands

static void print_menu(void)
{
    xil_printf("\r\n");
    xil_printf("==========================================================\r\n");
    xil_printf("  ECE 520/L Design Project Part 2 - SPI Sensor SoC\r\n");
    xil_printf("  PMOD ALS Ambient Light Sensor via SPI Controller IP\r\n");
    xil_printf("  Name: %s\r\n", STUDENT_NAME);
    xil_printf("==========================================================\r\n");
    xil_printf("  1 : Single SPI read (uses current SPI_EN)\r\n");
    xil_printf("  2 : Enable SPI controller  (SPI_EN = 1)\r\n");
    xil_printf("  3 : Disable SPI controller (SPI_EN = 0)\r\n");
    xil_printf("  4 : Read all registers + current light level\r\n");
    xil_printf("  5 : Set CLK_DIV (hex, 0x06 - 0x18)\r\n");
    xil_printf("  6 : 16 reads ~100 ms apart, show min / avg / max\r\n");
    xil_printf("  h : Show this menu\r\n");
    xil_printf("  r : Software reset (SW_RST)\r\n");
    xil_printf("==========================================================\r\n");
}

//1
static void cmd_single_read(void)
{
    u32 rx = 0, polls = 0;
    u32 spi_en = (spi_read(SPI_CTRL_REG) & CTRL_SPI_EN_BIT) ? 1u : 0u;

    xil_printf("Single SPI read (SPI_EN = %d)...\r\n", spi_en);
    if (spi_single_read(&rx, &polls)) {
        xil_printf("  RX_DATA     = 0x%04x\r\n", rx);
        xil_printf("  Light level = %d (0x%02x) / 255\r\n", light_level(rx), light_level(rx));
        xil_printf("  Completed after %d status polls\r\n", polls);
    } else {
        xil_printf("  TIMEOUT: transfer did not complete after %d status polls.\r\n", polls);
        if (!spi_en)
            xil_printf("  SPI_EN is 0 - the transfer never started. Press '2' to enable.\r\n");
    }
}

// 2/3
static void cmd_set_enable(int enable)
{
    /* Only SPI_EN is written; START is written as 0 so no transfer begins */
    spi_write(SPI_CTRL_REG, enable ? CTRL_SPI_EN_BIT : 0u);
    xil_printf("SPI controller %s. SPI_CTRL_REG = 0x%08x\r\n",
               enable ? "ENABLED" : "DISABLED", spi_read(SPI_CTRL_REG));
}

//4
static void cmd_dump_regs(void)
{
    u32 rev     = spi_read(FPGA_REV_REG);
    u32 sw_rst  = spi_read(SW_RST_REG);
    u32 ctrl    = spi_read(SPI_CTRL_REG);
    u32 status  = spi_read(SPI_STATUS_REG);    /* note: clears DONE */
    u32 tx      = spi_read(SPI_TX_REG);
    u32 rx      = spi_read(SPI_RX_REG);
    u32 clk_div = spi_read(SPI_CLK_DIV_REG);

    xil_printf("SPI Controller registers (base 0x%08x):\r\n", SPI_CTRL_BASE);
    xil_printf("  [0x%02x] FPGA_REV_REG    = 0x%08x\r\n", FPGA_REV_REG, rev);
    xil_printf("  [0x%02x] SW_RST_REG      = 0x%08x\r\n", SW_RST_REG, sw_rst);
    xil_printf("  [0x%02x] SPI_CTRL_REG    = 0x%08x  (SPI_EN = %d, START = %d)\r\n",
               SPI_CTRL_REG, ctrl, (ctrl >> 1) & 1u, ctrl & 1u);
    xil_printf("  [0x%02x] SPI_STATUS_REG  = 0x%08x  (DONE = %d, BUSY = %d)\r\n",
               SPI_STATUS_REG, status, (status >> 1) & 1u, status & 1u);
    xil_printf("  [0x%02x] SPI_TX_REG      = 0x%08x\r\n", SPI_TX_REG, tx);
    xil_printf("  [0x%02x] SPI_RX_REG      = 0x%08x\r\n", SPI_RX_REG, rx);
    xil_printf("  [0x%02x] SPI_CLK_DIV_REG = 0x%08x  (SCLK = ", SPI_CLK_DIV_REG, clk_div);
    print_sclk(clk_div & 0xFFu);
    xil_printf(")\r\n");
    xil_printf("  Current light level (from SPI_RX_REG) = %d (0x%02x) / 255\r\n",
               light_level(rx), light_level(rx));
    xil_printf("  (Reading SPI_STATUS_REG clears DONE.)\r\n");
}


static int read_hex(u32 *value)
{
    char buf[12];
    int len = 0;
    int i, start;
    u32 v = 0;

    for (;;) {
        char c = inbyte();
        if (c == '\r' || c == '\n') {
            xil_printf("\r\n");
            break;
        }
        if ((c == '\b' || c == 0x7F) && len > 0) {     /* backspace */
            len--;
            xil_printf("\b \b");
            continue;
        }
        if (len < (int)sizeof(buf) - 1 && c >= 0x20 && c < 0x7F) {
            buf[len++] = c;
            outbyte(c);
        }
    }
    buf[len] = '\0';

    start = 0;
    if (len >= 2 && buf[0] == '0' && (buf[1] == 'x' || buf[1] == 'X'))
        start = 2;
    if (start >= len)
        return 0;                       /* nothing entered */
    if (len - start > 8)
        return 0;                       /* more than 32 bits */

    for (i = start; i < len; i++) {
        char c = buf[i];
        u32 d;
        if (c >= '0' && c <= '9')      d = (u32)(c - '0');
        else if (c >= 'a' && c <= 'f') d = (u32)(c - 'a' + 10);
        else if (c >= 'A' && c <= 'F') d = (u32)(c - 'A' + 10);
        else return 0;                  /* not a hex digit */
        v = (v << 4) | d;
    }
    *value = v;
    return 1;
}

//5
static void cmd_set_clk_div(void)
{
    u32 div, readback;

    xil_printf("Enter new CLK_DIV in hex (0x%02x - 0x%02x): ", CLK_DIV_MIN, CLK_DIV_MAX);
    if (!read_hex(&div)) {
        xil_printf("Invalid hex value. CLK_DIV unchanged.\r\n");
        return;
    }
    if (div < CLK_DIV_MIN || div > CLK_DIV_MAX) {
        xil_printf("Rejected 0x%x: must be 0x%02x - 0x%02x (ADC081S021 needs 1 - 4 MHz SCLK).\r\n",
                   div, CLK_DIV_MIN, CLK_DIV_MAX);
        xil_printf("CLK_DIV unchanged (0x%02x).\r\n", spi_read(SPI_CLK_DIV_REG) & 0xFFu);
        return;
    }

    spi_write(SPI_CLK_DIV_REG, div);
    readback = spi_read(SPI_CLK_DIV_REG) & 0xFFu;
    if (readback == div) {
        xil_printf("CLK_DIV write OK. SPI_CLK_DIV_REG = 0x%02x (%d)\r\n", readback, readback);
    } else {
        xil_printf("CLK_DIV write FAILED: wrote 0x%02x, read back 0x%02x\r\n", div, readback);
    }
    xil_printf("SCLK = ");
    print_sclk(readback);
    xil_printf("\r\n");
}

//6
static void cmd_multi_read(void)
{
    u32 samples[NUM_SAMPLES];
    u32 i, rx, min, max, sum = 0;

    xil_printf("Reading %d samples, ~100 ms apart...\r\n", NUM_SAMPLES);
    for (i = 0; i < NUM_SAMPLES; i++) {
        if (!spi_single_read(&rx, NULL)) {
            xil_printf("  Sample %2d: TIMEOUT", i + 1);
            if (!(spi_read(SPI_CTRL_REG) & CTRL_SPI_EN_BIT))
                xil_printf(" (SPI_EN = 0, press '2' to enable)");
            xil_printf(". Aborting.\r\n");
            return;
        }
        samples[i] = light_level(rx);
        sum += samples[i];
        xil_printf("  Sample %2d: RX = 0x%04x  light = %3d\r\n", i + 1, rx, samples[i]);
        if (i < NUM_SAMPLES - 1)
            usleep(SAMPLE_DELAY_US);
    }

    min = max = samples[0];
    for (i = 1; i < NUM_SAMPLES; i++) {
        if (samples[i] < min) min = samples[i];
        if (samples[i] > max) max = samples[i];
    }
    xil_printf("Results over %d samples (raw 8-bit):\r\n", NUM_SAMPLES);
    xil_printf("  Min = %d\r\n", min);
    xil_printf("  Avg = %d.%02d\r\n", (sum * 100u / NUM_SAMPLES) / 100u,
                                      (sum * 100u / NUM_SAMPLES) % 100u);
    xil_printf("  Max = %d\r\n", max);
}

// r
static void cmd_sw_reset(void)
{
    spi_write(SW_RST_REG, SW_RST_BIT);
    xil_printf("Software reset issued (SW_RST self-clears).\r\n");
    xil_printf("  SPI_STATUS_REG  = 0x%08x (DONE cleared)\r\n", spi_read(SPI_STATUS_REG));
    xil_printf("  SPI_RX_REG      = 0x%08x (RX_DATA cleared)\r\n", spi_read(SPI_RX_REG));
    xil_printf("  SPI_CTRL_REG    = 0x%08x (SPI_EN kept)\r\n", spi_read(SPI_CTRL_REG));
    xil_printf("  SPI_CLK_DIV_REG = 0x%08x (CLK_DIV kept)\r\n", spi_read(SPI_CLK_DIV_REG));
}



int main(void)
{
    u32 rev;

    init_platform();

    rev = spi_read(FPGA_REV_REG);
    xil_printf("\r\nSPI Controller found at 0x%08x, FPGA_REV_REG = 0x%08x\r\n",
               SPI_CTRL_BASE, rev);

    spi_write(SPI_CLK_DIV_REG, CLK_DIV_DEFAULT);
    xil_printf("CLK_DIV initialized to 0x%02x, SCLK = ", spi_read(SPI_CLK_DIV_REG) & 0xFFu);
    print_sclk(spi_read(SPI_CLK_DIV_REG) & 0xFFu);
    xil_printf(". SPI_EN = 0 (press '2' to enable).\r\n");

    print_menu();

    while (1) {
        char key;

        do {
            key = inbyte();                     /* ignore stray CR/LF */
        } while (key == '\r' || key == '\n');
        xil_printf("%c\r\n", key);

        switch (key) {
        case '1': cmd_single_read();   break;
        case '2': cmd_set_enable(1);   break;
        case '3': cmd_set_enable(0);   break;
        case '4': cmd_dump_regs();     break;
        case '5': cmd_set_clk_div();   break;
        case '6': cmd_multi_read();    break;
        case 'h':
        case 'H': print_menu();        break;
        case 'r':
        case 'R': cmd_sw_reset();      break;
        default:
            xil_printf("Unknown command '%c'. Press 'h' for the menu.\r\n", key);
            break;
        }
    }

    cleanup_platform();
    return 0;
}
