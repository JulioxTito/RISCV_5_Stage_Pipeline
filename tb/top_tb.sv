`timescale 1ns / 1ps

module top_tb;
    logic clk;
    logic rst;
    logic [31:0] probe_reg1;

    riscv_top dut (
        .clk(clk),
        .rst(rst),
        .probe_reg1(probe_reg1)
    );

    always #10 clk = ~clk;

    initial begin
        $dumpfile("waveform_pipeline.vcd");
        $dumpvars(0, top_tb);

        clk = 0;
        rst = 1;

        // Test instructions:
        // 0: ADD R1 = R2 + R5   (2 + 5 = 7)
        // 1: SUB R4 = R1 - R3   (7 - 3 = 4, forwarded R1)
        // 2: ADD R6 = R4 + R1   (4 + 7 = 11, forwarded R4 and R1)
        dut.u_fetch.instr_mem[0] = {6'b000000, 5'd2, 5'd5, 5'd1, 5'd0, 6'b100000};
        dut.u_fetch.instr_mem[1] = {6'b000000, 5'd1, 5'd3, 5'd4, 5'd0, 6'b100010};
        dut.u_fetch.instr_mem[2] = {6'b000000, 5'd4, 5'd1, 5'd6, 5'd0, 6'b100000};

        for (int i = 3; i < 32; i++) dut.u_fetch.instr_mem[i] = 32'd0;

        #25;
        rst = 0;

        #140;

        $display("R[1] = %0d (Expected: 7)", dut.u_decode.rf.R[1]);
        $display("R[4] = %0d (Expected: 4)", dut.u_decode.rf.R[4]);
        $display("R[6] = %0d (Expected: 11)", dut.u_decode.rf.R[6]);

        if (dut.u_decode.rf.R[1] == 7 && dut.u_decode.rf.R[4] == 4 && dut.u_decode.rf.R[6] == 11)
            $display("TEST PASSED");
        else
            $display("TEST FAILED");

        $finish;
    end

    // Self-checking pipeline invariants (ModelSim Starter Edition compatible)
    logic [31:0] prev_pc;
    logic        prev_stall;

    always @(posedge clk) begin
        if (rst) begin
            prev_pc    <= 32'd0;
            prev_stall <= 1'b0;
        end else begin
            // 1. Mutual exclusion: never read and write data memory in the same cycle
            if ((dut.id_mem_read && dut.id_mem_write) ||
                (dut.ex_mem_read && dut.ex_mem_write) ||
                (dut.mem_read_m  && dut.mem_write_m)) begin
                $error("INVARIANT FAIL [%0t]: mem_read and mem_write both asserted", $time);
            end

            // 2. Stall hold: if PC was stalled on the previous cycle, PC must hold its value
            if (prev_stall && (dut.if_pc !== prev_pc)) begin
                $error("INVARIANT FAIL [%0t]: PC changed during stall (prev=%h, curr=%h)",
                       $time, prev_pc, dut.if_pc);
            end

            // 3. No X/Z on control signals during active execution
            if ($isunknown({dut.id_reg_write,  dut.id_mem_read,  dut.id_mem_write,
                            dut.ex_reg_write,  dut.ex_mem_read,  dut.ex_mem_write,
                            dut.mem_reg_write, dut.mem_read_m,   dut.mem_write_m})) begin
                $error("INVARIANT FAIL [%0t]: Unknown (X/Z) detected on control signals", $time);
            end

            prev_pc    <= dut.if_pc;
            prev_stall <= !dut.pc_write;
        end
    end
endmodule
