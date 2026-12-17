`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Testbench: tb_spi_controller_v1_0
//   AXI-Lite testbench for the SPI Controller IP. A simple AXI-Lite master
//   (axi_write / axi_read tasks) drives the register interface, and a
//   behavioral PMOD ALS (ADC081S021-style) slave drives miso on every SCLK
//   falling edge, MSB first.
//
//   Checks (Design Project Part 2, Section 4):
//    1. FPGA_REV_REG (0x00) reads 0x5200_0006
//    2. Write 0x06 to SPI_CLK_DIV_REG, read back 0x06
//    3. SPI_TX_REG = 0x0000, SPI_CTRL_REG = 0x3 -> SPI_STATUS_REG BUSY = 1
//    4. Known MISO frame, wait for BUSY = 0, SPI_RX_REG matches the frame
//    5. SPI_EN = 0 + START does not start a transfer (BUSY = 0, cs_n = 1)
//    6. After a transfer, SPI_STATUS_REG reads DONE = 1, then DONE = 0
//    7. SPI_CTRL_REG bit 0 (START) reads back 0 after writing START = 1
//    8. SW_RST clears DONE and RX_DATA, keeps CLK_DIV and SPI_EN
//    9. Reserved bits in every register read back 0
//////////////////////////////////////////////////////////////////////////////////

module tb_spi_controller_v1_0;

    localparam CLK_PERIOD = 20;            // 50 MHz FCLK_CLK0
    localparam ADDR_W     = 5;
    localparam DATA_W     = 32;

    // Register offsets
    localparam [ADDR_W-1:0] FPGA_REV_REG    = 5'h00,
                            SW_RST_REG      = 5'h04,
                            SPI_CTRL_REG    = 5'h08,
                            SPI_STATUS_REG  = 5'h0C,
                            SPI_TX_REG      = 5'h10,
                            SPI_RX_REG      = 5'h14,
                            SPI_CLK_DIV_REG = 5'h18,
                            UNUSED_REG      = 5'h1C;

    localparam [31:0] EXP_FPGA_REV = 32'h5200_0006;
    localparam [15:0] ALS_FRAME    = 16'h1940;  // ADC value 0xCA in bits [12:5]

    // ------------------------------------------------------------------
    // DUT signals
    // ------------------------------------------------------------------
    reg                   aclk    = 1'b0;
    reg                   aresetn = 1'b0;

    reg  [ADDR_W-1:0]     awaddr  = 0;
    reg  [2:0]            awprot  = 3'b000;
    reg                   awvalid = 1'b0;
    wire                  awready;
    reg  [DATA_W-1:0]     wdata   = 0;
    reg  [DATA_W/8-1:0]   wstrb   = 4'hF;
    reg                   wvalid  = 1'b0;
    wire                  wready;
    wire [1:0]            bresp;
    wire                  bvalid;
    reg                   bready  = 1'b0;
    reg  [ADDR_W-1:0]     araddr  = 0;
    reg  [2:0]            arprot  = 3'b000;
    reg                   arvalid = 1'b0;
    wire                  arready;
    wire [DATA_W-1:0]     rdata;
    wire [1:0]            rresp;
    wire                  rvalid;
    reg                   rready  = 1'b0;

    wire sclk;
    wire cs_n;
    wire mosi;
    reg  miso = 1'b0;

    integer errors = 0;

    spi_controller_v1_0 #(
        .C_S00_AXI_DATA_WIDTH (DATA_W),
        .C_S00_AXI_ADDR_WIDTH (ADDR_W)
    ) dut (
        .sclk            (sclk),
        .cs_n            (cs_n),
        .mosi            (mosi),
        .miso            (miso),
        .s00_axi_aclk    (aclk),
        .s00_axi_aresetn (aresetn),
        .s00_axi_awaddr  (awaddr),
        .s00_axi_awprot  (awprot),
        .s00_axi_awvalid (awvalid),
        .s00_axi_awready (awready),
        .s00_axi_wdata   (wdata),
        .s00_axi_wstrb   (wstrb),
        .s00_axi_wvalid  (wvalid),
        .s00_axi_wready  (wready),
        .s00_axi_bresp   (bresp),
        .s00_axi_bvalid  (bvalid),
        .s00_axi_bready  (bready),
        .s00_axi_araddr  (araddr),
        .s00_axi_arprot  (arprot),
        .s00_axi_arvalid (arvalid),
        .s00_axi_arready (arready),
        .s00_axi_rdata   (rdata),
        .s00_axi_rresp   (rresp),
        .s00_axi_rvalid  (rvalid),
        .s00_axi_rready  (rready)
    );

    always #(CLK_PERIOD/2) aclk = ~aclk;

    // ------------------------------------------------------------------
    // Behavioral PMOD ALS: shifts slave_frame out on miso at each SCLK
    // falling edge (MSB first) while cs_n is low; counts SCLK rising edges.
    // ------------------------------------------------------------------
    reg [15:0] slave_frame = ALS_FRAME;
    reg [15:0] slave_sh    = 16'h0000;
    integer    sclk_rises  = 0;
    integer    n_cs_falls  = 0;

    always @(negedge cs_n) begin
        if (aresetn) begin
            slave_sh   = slave_frame;
            sclk_rises = 0;
            n_cs_falls = n_cs_falls + 1;
        end
    end

    always @(negedge sclk) begin
        if (aresetn && cs_n === 1'b0) begin
            miso     <= slave_sh[15];
            slave_sh <= {slave_sh[14:0], 1'b0};
        end
    end

    always @(posedge sclk) begin
        if (aresetn && cs_n === 1'b0) sclk_rises = sclk_rises + 1;
    end

    always @(posedge cs_n) begin
        if (aresetn && sclk_rises != 16) begin
            $display("[%0t] ERROR: cs_n released after %0d SCLK rising edges (expected 16)",
                     $time, sclk_rises);
            errors = errors + 1;
        end
    end

    // SCLK must idle high whenever cs_n is high
    always @(negedge aclk) begin
        if (aresetn && cs_n === 1'b1 && sclk !== 1'b1) begin
            $display("[%0t] ERROR: sclk low while cs_n high", $time);
            errors = errors + 1;
        end
    end

    // ------------------------------------------------------------------
    // AXI-Lite master tasks (inputs driven on the falling edge)
    // ------------------------------------------------------------------
    task axi_write(input [ADDR_W-1:0] addr, input [31:0] data);
        integer timeout;
        begin
            @(negedge aclk);
            awaddr  = addr;
            wdata   = data;
            wstrb   = 4'hF;
            awvalid = 1'b1;
            wvalid  = 1'b1;
            bready  = 1'b1;
            timeout = 0;
            // wait until the slave raises awready/wready (handshake on next edge)
            while (!(awready && wready) && timeout < 100) begin
                @(negedge aclk);
                timeout = timeout + 1;
            end
            @(negedge aclk);
            awvalid = 1'b0;
            wvalid  = 1'b0;
            while (!bvalid && timeout < 100) begin
                @(negedge aclk);
                timeout = timeout + 1;
            end
            if (timeout >= 100) begin
                $display("[%0t] ERROR: AXI write to 0x%h timed out", $time, addr);
                errors = errors + 1;
            end else if (bresp != 2'b00) begin
                $display("[%0t] ERROR: AXI write to 0x%h BRESP = %b", $time, addr, bresp);
                errors = errors + 1;
            end
            @(negedge aclk);
            bready = 1'b0;
        end
    endtask

    task axi_read(input [ADDR_W-1:0] addr, output [31:0] data);
        integer timeout;
        begin
            @(negedge aclk);
            araddr  = addr;
            arvalid = 1'b1;
            rready  = 1'b1;
            timeout = 0;
            while (!arready && timeout < 100) begin
                @(negedge aclk);
                timeout = timeout + 1;
            end
            @(negedge aclk);
            arvalid = 1'b0;
            while (!rvalid && timeout < 100) begin
                @(negedge aclk);
                timeout = timeout + 1;
            end
            data = rdata;
            if (timeout >= 100) begin
                $display("[%0t] ERROR: AXI read from 0x%h timed out", $time, addr);
                errors = errors + 1;
            end else if (rresp != 2'b00) begin
                $display("[%0t] ERROR: AXI read from 0x%h RRESP = %b", $time, addr, rresp);
                errors = errors + 1;
            end
            @(negedge aclk);
            rready = 1'b0;
        end
    endtask

    // Read a register and compare (only the bits set in mask)
    task check_reg(input [ADDR_W-1:0] addr, input [31:0] mask,
                   input [31:0] expected, input [8*48-1:0] name);
        reg [31:0] value;
        begin
            axi_read(addr, value);
            if ((value & mask) !== (expected & mask)) begin
                $display("[%0t] ERROR: %0s (0x%h) = 0x%h, expected 0x%h (mask 0x%h)",
                         $time, name, addr, value, expected, mask);
                errors = errors + 1;
            end else begin
                $display("[%0t]   %0s (0x%h) = 0x%h  OK", $time, name, addr, value);
            end
        end
    endtask

    task check(input cond, input [8*64-1:0] msg);
        begin
            if (!cond) begin
                $display("[%0t] ERROR: %0s", $time, msg);
                errors = errors + 1;
            end
        end
    endtask

    // Poll SPI_STATUS_REG until BUSY = 0; returns the last status value
    task wait_not_busy(output [31:0] status);
        integer polls;
        begin
            polls = 0;
            axi_read(SPI_STATUS_REG, status);
            while (status[0] && polls < 1000) begin
                axi_read(SPI_STATUS_REG, status);
                polls = polls + 1;
            end
            check(polls < 1000, "timeout waiting for BUSY to clear");
        end
    endtask

    // Wait for the transfer to finish without touching SPI_STATUS_REG
    // (so DONE stays latched): watch cs_n go high, then a few extra cycles
    task wait_transfer_end_no_read;
        integer timeout;
        begin
            timeout = 0;
            while (cs_n !== 1'b0 && timeout < 100) begin
                @(negedge aclk); timeout = timeout + 1;
            end
            timeout = 0;
            while (cs_n !== 1'b1 && timeout < 20000) begin
                @(negedge aclk); timeout = timeout + 1;
            end
            check(timeout < 20000, "timeout waiting for cs_n to deassert");
            repeat (5) @(negedge aclk);
        end
    endtask

    reg [31:0] rd;
    integer    k, cs_before;

    initial begin
        $display("==== tb_spi_controller_v1_0 ====");

        aresetn = 1'b0;
        repeat (16) @(negedge aclk);
        aresetn = 1'b1;
        repeat (5) @(negedge aclk);
        check(cs_n === 1'b1 && sclk === 1'b1, "cs_n/sclk not idle high after reset");

        // ------------------------------------------------------------
        $display("Test 1: FPGA_REV_REG");
        check_reg(FPGA_REV_REG, 32'hFFFF_FFFF, EXP_FPGA_REV, "FPGA_REV_REG");

        // ------------------------------------------------------------
        $display("Test 2: SPI_CLK_DIV_REG write/read 0x06");
        axi_write(SPI_CLK_DIV_REG, 32'h0000_0006);
        check_reg(SPI_CLK_DIV_REG, 32'hFFFF_FFFF, 32'h0000_0006, "SPI_CLK_DIV_REG");

        // ------------------------------------------------------------
        $display("Test 3: start a transfer, BUSY = 1");
        slave_frame = ALS_FRAME;
        axi_write(SPI_TX_REG,   32'h0000_0000);
        axi_write(SPI_CTRL_REG, 32'h0000_0003);           // SPI_EN = 1, START = 1
        axi_read(SPI_STATUS_REG, rd);
        $display("[%0t]   SPI_STATUS_REG = 0x%h", $time, rd);
        check(rd[0] == 1'b1, "BUSY not set after START");
        check(rd[1] == 1'b0, "DONE set while transfer in progress");
        check(cs_n === 1'b0, "cs_n not asserted during transfer");

        // ------------------------------------------------------------
        $display("Test 4: wait for BUSY = 0, check SPI_RX_REG = 0x%h", ALS_FRAME);
        wait_not_busy(rd);
        check_reg(SPI_RX_REG, 32'hFFFF_FFFF, {16'h0, ALS_FRAME}, "SPI_RX_REG");
        axi_read(SPI_RX_REG, rd);
        $display("[%0t]   light level = (RX >> 5) & 0xFF = 0x%h (%0d)",
                 $time, (rd >> 5) & 8'hFF, (rd >> 5) & 8'hFF);
        check(((rd >> 5) & 8'hFF) == 8'hCA, "8-bit light value != 0xCA");

        // ------------------------------------------------------------
        $display("Test 5: SPI_EN = 0 then START does not start a transfer");
        axi_read(SPI_STATUS_REG, rd);                     // clear any DONE
        cs_before = n_cs_falls;
        axi_write(SPI_CTRL_REG, 32'h0000_0000);           // SPI_EN = 0
        axi_write(SPI_CTRL_REG, 32'h0000_0001);           // START = 1, SPI_EN = 0
        for (k = 0; k < 300; k = k + 1) begin
            @(negedge aclk);
            check(cs_n === 1'b1, "cs_n asserted with SPI_EN = 0");
        end
        axi_read(SPI_STATUS_REG, rd);
        check(rd[0] == 1'b0, "BUSY set with SPI_EN = 0");
        check(rd[1] == 1'b0, "DONE set with SPI_EN = 0");
        check(n_cs_falls == cs_before, "a transfer started with SPI_EN = 0");

        // ------------------------------------------------------------
        $display("Test 6: DONE = 1 on first status read, 0 on second");
        slave_frame = 16'h0FE0;                            // ADC value 0x7F
        axi_write(SPI_CTRL_REG, 32'h0000_0003);
        wait_transfer_end_no_read;
        axi_read(SPI_STATUS_REG, rd);
        $display("[%0t]   1st SPI_STATUS_REG = 0x%h", $time, rd);
        check(rd[1] == 1'b1 && rd[0] == 1'b0, "first status read: expected DONE = 1, BUSY = 0");
        axi_read(SPI_STATUS_REG, rd);
        $display("[%0t]   2nd SPI_STATUS_REG = 0x%h", $time, rd);
        check(rd[1] == 1'b0, "second status read: DONE not cleared");
        check_reg(SPI_RX_REG, 32'hFFFF_FFFF, 32'h0000_0FE0, "SPI_RX_REG");

        // ------------------------------------------------------------
        $display("Test 7: START reads back as 0");
        slave_frame = 16'h1FE0;
        axi_write(SPI_CTRL_REG, 32'h0000_0003);
        axi_read(SPI_CTRL_REG, rd);
        $display("[%0t]   SPI_CTRL_REG = 0x%h", $time, rd);
        check(rd[0] == 1'b0, "START bit did not self-clear");
        check(rd[1] == 1'b1, "SPI_EN not retained");

        // ------------------------------------------------------------
        $display("Test 8: SW_RST clears DONE / RX_DATA, keeps CLK_DIV / SPI_EN");
        wait_transfer_end_no_read;                         // DONE latched, RX = 0x1FE0
        axi_write(SW_RST_REG, 32'h0000_0001);
        check_reg(SW_RST_REG,      32'hFFFF_FFFF, 32'h0000_0000, "SW_RST_REG");
        check_reg(SPI_STATUS_REG,  32'hFFFF_FFFF, 32'h0000_0000, "SPI_STATUS_REG");
        check_reg(SPI_RX_REG,      32'hFFFF_FFFF, 32'h0000_0000, "SPI_RX_REG");
        check_reg(SPI_CLK_DIV_REG, 32'hFFFF_FFFF, 32'h0000_0006, "SPI_CLK_DIV_REG");
        check_reg(SPI_CTRL_REG,    32'hFFFF_FFFF, 32'h0000_0002, "SPI_CTRL_REG");
        // controller still works after a software reset
        slave_frame = ALS_FRAME;
        axi_write(SPI_CTRL_REG, 32'h0000_0003);
        wait_not_busy(rd);
        check_reg(SPI_RX_REG, 32'hFFFF_FFFF, {16'h0, ALS_FRAME}, "SPI_RX_REG after SW_RST");

        // ------------------------------------------------------------
        $display("Test 9: reserved bits read back as 0");
        // write all-ones (START left at 0 so no transfer starts)
        axi_write(SPI_TX_REG,      32'hFFFF_FFFF);
        axi_write(SPI_CLK_DIV_REG, 32'hFFFF_FFFF);
        axi_write(SPI_CTRL_REG,    32'hFFFF_FFFE);
        axi_write(FPGA_REV_REG,    32'hFFFF_FFFF);         // read-only
        axi_write(SPI_STATUS_REG,  32'hFFFF_FFFF);         // read-only
        axi_write(SPI_RX_REG,      32'hFFFF_FFFF);         // read-only
        axi_write(UNUSED_REG,      32'hFFFF_FFFF);         // unused
        check_reg(FPGA_REV_REG,    32'hFFFF_FFFF, EXP_FPGA_REV,  "FPGA_REV_REG");
        check_reg(SW_RST_REG,      32'hFFFF_FFFF, 32'h0000_0000, "SW_RST_REG");
        check_reg(SPI_CTRL_REG,    32'hFFFF_FFFF, 32'h0000_0002, "SPI_CTRL_REG");
        check_reg(SPI_STATUS_REG,  32'hFFFF_FFFC, 32'h0000_0000, "SPI_STATUS_REG");
        check_reg(SPI_TX_REG,      32'hFFFF_FFFF, 32'h0000_FFFF, "SPI_TX_REG");
        check_reg(SPI_RX_REG,      32'hFFFF_FFFF, {16'h0, ALS_FRAME}, "SPI_RX_REG");
        check_reg(SPI_CLK_DIV_REG, 32'hFFFF_FFFF, 32'h0000_00FF, "SPI_CLK_DIV_REG");
        check_reg(UNUSED_REG,      32'hFFFF_FFFF, 32'h0000_0000, "UNUSED 0x1C");
        axi_write(SW_RST_REG,      32'hFFFF_FFFF);
        check_reg(SW_RST_REG,      32'hFFFF_FFFF, 32'h0000_0000, "SW_RST_REG");

        repeat (10) @(negedge aclk);
        if (errors == 0) $display("==== tb_spi_controller_v1_0 PASSED ====");
        else             $display("==== tb_spi_controller_v1_0 FAILED: %0d error(s) ====", errors);
        $finish;
    end

endmodule
