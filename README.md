# Design-Project-SPI-part2

ECE 520/L Design Project Part 2: the Part 1 SPI master packaged as a custom AXI-Lite IP, used to read a Digilent PMOD ALS ambient light sensor (TI ADC081S021) from a Vitis C application.

## Register map

Base address `0x43C0_0000`, 64K range. Reserved bits read back as 0.

| Offset | Register | Fields |
|---|---|---|
| 0x00 | FPGA_REV_REG | `[31:0]` revision, RO (`0x5200_0006`) |
| 0x04 | SW_RST_REG | `[0]` SW_RST, WO, self-clearing. Resets the SPI master and clears DONE / RX_DATA; config registers keep their values |
| 0x08 | SPI_CTRL_REG | `[1]` SPI_EN, RW · `[0]` START, WO, self-clearing (reads 0) |
| 0x0C | SPI_STATUS_REG | `[1]` DONE, latched, cleared on read · `[0]` BUSY |
| 0x10 | SPI_TX_REG | `[15:0]` TX_DATA, RW |
| 0x14 | SPI_RX_REG | `[15:0]` RX_DATA, RO. Light level = `(RX_DATA >> 5) & 0xFF` |
| 0x18 | SPI_CLK_DIV_REG | `[7:0]` CLK_DIV, RW. SCLK = 50 MHz / (2 × (CLK_DIV + 1)); the ADC needs 0x06–0x18 (3.57–1 MHz) |

## Hardware

![Block design](screenshots/block_design.png)

![Address editor](screenshots/address_editor.png)

- Zynq PS with FCLK_CLK0 = 50 MHz, connected to the SPI Controller IP through an AXI interconnect
- `cs_n`, `mosi`, `miso` and `sclk` made external and constrained in `Zybo-Z7.xdc`
- PMOD ALS plugged into the **top row of PMOD JA**

| Port | Pin | PMOD JA | PMOD ALS |
|---|---|---|---|
| `cs_n` | N15 | 1 | CS |
| `mosi` | L14 | 2 | NC |
| `miso` | K16 | 3 | SDO |
| `sclk` | K14 | 4 | SCK |



## AXI-Lite testbench

`tb_spi_controller_v1_0` drives the IP through AXI-Lite write and read tasks. It checks the revision register, CLK_DIV write and readback, BUSY during a transfer, RX_DATA = 0x1940 (light value 202), that START is ignored when SPI_EN = 0, DONE clearing on read, START reading back as 0, SW_RST behavior, and that reserved bits read 0. 

![AXI-Lite testbench waveform](screenshots/tb_spi_controller_v1_0.png)


## Vitis application

Serial terminal settings: 115200 baud. The menu program is in `spi_ctrl_soc_sjh_vitis/spi_ctrl_soc_app/src/helloworld.c`.

| Key | Command |
|---|---|
| `1` | Single SPI read, keeping the current SPI_EN (reports a timeout if SPI_EN = 0) |
| `2` / `3` | Enable / disable the SPI controller |
| `4` | Print all registers and the current 8-bit light level |
| `5` | Set CLK_DIV in hex (0x06–0x18) and show the resulting SCLK |
| `6` | 16 reads about 100 ms apart, then min / average / max |
| `h` | Show the menu |
| `r` | Software reset |



