module spi_filter_select (
    input  logic       aclk,
    input  logic       aresetn,
    input  logic       spi_cs_n,
    input  logic       spi_sck,
    input  logic       spi_mosi,
    output logic [1:0] filter_mode
);
    // SPI mode 0, MSB first. SCK is sampled in the AXI clock domain.
    (* ASYNC_REG = "TRUE" *) logic [1:0] cs_sync, sck_sync, mosi_sync;
    logic cs_last, sck_last;
    logic [7:0] rx_byte;
    logic [3:0] bit_count;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            cs_sync   <= '1;
            sck_sync  <= '0;
            mosi_sync <= '0;
            cs_last   <= 1'b1;
            sck_last  <= 1'b0;
        end else begin
            cs_sync   <= {cs_sync[0], spi_cs_n};
            sck_sync  <= {sck_sync[0], spi_sck};
            mosi_sync <= {mosi_sync[0], spi_mosi};
            cs_last   <= cs_sync[1];
            sck_last  <= sck_sync[1];
        end
    end

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            rx_byte     <= '0;
            bit_count   <= '0;
            filter_mode <= '0;
        end else if (cs_sync[1]) begin
            if (!cs_last && (bit_count == 4'd8) && (rx_byte[7:2] == 6'd0))
                filter_mode <= rx_byte[1:0];
            rx_byte   <= '0;
            bit_count <= '0;
        end else if (!sck_last && sck_sync[1] && (bit_count < 4'd9)) begin
            rx_byte   <= {rx_byte[6:0], mosi_sync[1]};
            bit_count <= bit_count + 1'b1;
        end
    end
endmodule
