`timescale 1ns/1ps
`include "panel_config.svh"

module tb_ld3320_spi_stream;
    logic clk=0, rst=1;
    logic req_valid=0, req_read=0;
    logic [7:0] req_addr=0, req_data=0;
    logic stream_valid=0;
    logic [7:0] stream_addr=0;
    logic [31:0] stream_data=0;
    logic [2:0] stream_len=0;
    wire req_ready, rsp_valid, stream_ready, stream_done, cs_n, sck, sdi;
    wire [7:0] rsp_data;
    logic [47:0] captured=0, expected=0;
    integer bit_count=0, done_count=0;

    always #5 clk=~clk;
    ld3320_spi #(.HALF_CYCLES(1), .CPOL(0), .CPHA(0)) dut (
        .clk(clk), .rst(rst), .req_valid(req_valid), .req_ready(req_ready), .req_read(req_read),
        .req_addr(req_addr), .req_data(req_data), .rsp_valid(rsp_valid), .rsp_data(rsp_data),
        .stream_valid(stream_valid), .stream_ready(stream_ready), .stream_addr(stream_addr),
        .stream_data(stream_data), .stream_len(stream_len), .stream_done(stream_done),
        .cs_n(cs_n), .sck(sck), .sdi(sdi), .sdo(1'b0)
    );

    always @(posedge sck) begin
        if (cs_n) $fatal(1,"SCK rising edge outside active CS frame");
        captured <= {captured[46:0],sdi};
        bit_count <= bit_count+1;
    end
    always @(posedge stream_done) done_count<=done_count+1;

    task automatic send_stream(input [2:0] len, input [31:0] payload);
        begin
            wait(stream_ready);
            @(negedge clk); captured=0; bit_count=0;
            stream_addr=8'h01; stream_data=payload; stream_len=len; stream_valid=1;
            @(negedge clk); stream_valid=0;
            @(posedge stream_done); #1;
            case (len)
                1: expected={24'd0,`PANEL_LD_SPI_WRITE,8'h01,payload[7:0]};
                2: expected={16'd0,`PANEL_LD_SPI_WRITE,8'h01,payload[15:0]};
                3: expected={8'd0,`PANEL_LD_SPI_WRITE,8'h01,payload[23:0]};
                default: expected={`PANEL_LD_SPI_WRITE,8'h01,payload};
            endcase
            if (!cs_n || bit_count != (len+2)*8 || captured !== expected)
                $fatal(1,"Stream len=%0d bits=%0d captured=%012h expected=%012h",
                       len,bit_count,captured,expected);
            repeat(2) @(negedge clk);
        end
    endtask

    initial begin
        repeat(3) @(negedge clk); rst=0;
        send_stream(1,32'hFFF348C4);
        send_stream(2,32'hFFF348C4);
        send_stream(3,32'hFFF348C4);
        send_stream(4,32'hFFF348C4);
        if (done_count != 4) $fatal(1,"Stream done pulse count=%0d",done_count);

        wait(req_ready);
        @(negedge clk); captured=0; bit_count=0;
        req_addr=8'hBC; req_data=8'h01; req_valid=1;
        @(negedge clk); req_valid=0;
        @(posedge rsp_valid); #1;
        expected={24'd0,`PANEL_LD_SPI_WRITE,8'hBC,8'h01};
        if (bit_count != 24 || captured !== expected || !cs_n)
            $fatal(1,"Normal 24-bit transaction changed bits=%0d data=%012h",bit_count,captured);
        $display("PASS: tb_ld3320_spi_stream (single frame engine, 1..4 byte FIFO order, CS hold, normal 24-bit compatibility)");
        $finish;
    end
    initial #100000 $fatal(1,"SPI stream timeout");
endmodule
