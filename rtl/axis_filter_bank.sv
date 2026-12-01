module axis_filter_bank (
    input  logic               aclk,
    input  logic               aresetn,
    input  logic               spi_cs_n,
    input  logic               spi_sck,
    input  logic               spi_mosi,
    input  logic signed [15:0] s_axis_tdata,
    input  logic               s_axis_tvalid,
    output logic               s_axis_tready,
    output logic signed [23:0] m_axis_tdata,
    output logic               m_axis_tvalid,
    input  logic               m_axis_tready,
    output logic [2:0]         filter_enable,

    output logic signed [15:0] bp_s_axis_tdata,
    output logic               bp_s_axis_tvalid,
    input  logic               bp_s_axis_tready,
    input  logic signed [23:0] bp_m_axis_tdata,
    input  logic               bp_m_axis_tvalid,
    output logic               bp_m_axis_tready,

    output logic signed [15:0] hp_s_axis_tdata,
    output logic               hp_s_axis_tvalid,
    input  logic               hp_s_axis_tready,
    input  logic signed [23:0] hp_m_axis_tdata,
    input  logic               hp_m_axis_tvalid,
    output logic               hp_m_axis_tready
);
    localparam logic [1:0] MODE_LP = 2'd1, MODE_BP = 2'd2, MODE_HP = 2'd3;
    logic [1:0] filter_mode;
    logic lp_ready, lp_valid, output_available;
    logic signed [23:0] lp_data, selected_data;
    logic selected_valid;

    spi_filter_select spi (
        .aclk, .aresetn, .spi_cs_n, .spi_sck, .spi_mosi, .filter_mode
    );

    assign filter_enable = {
        aresetn && (filter_mode == MODE_HP),
        aresetn && (filter_mode == MODE_BP),
        aresetn && (filter_mode == MODE_LP)
    };
    assign output_available = !m_axis_tvalid || m_axis_tready;

    cic_decimator low_pass (
        .aclk, .aresetn(filter_enable[0]),
        .s_axis_tdata, .s_axis_tvalid(s_axis_tvalid && filter_enable[0]),
        .s_axis_tready(lp_ready),
        .m_axis_tdata(lp_data), .m_axis_tvalid(lp_valid),
        .m_axis_tready(output_available && filter_enable[0])
    );

    assign bp_s_axis_tdata  = s_axis_tdata;
    assign bp_s_axis_tvalid = s_axis_tvalid && filter_enable[1];
    assign bp_m_axis_tready = output_available && filter_enable[1];
    assign hp_s_axis_tdata  = s_axis_tdata;
    assign hp_s_axis_tvalid = s_axis_tvalid && filter_enable[2];
    assign hp_m_axis_tready = output_available && filter_enable[2];

    always_comb begin
        s_axis_tready = 1'b0;
        selected_data = '0;
        selected_valid = 1'b0;
        case (filter_enable)
            3'b001: begin
                s_axis_tready = lp_ready;
                selected_data = lp_data;
                selected_valid = lp_valid;
            end
            3'b010: begin
                s_axis_tready = bp_s_axis_tready;
                selected_data = bp_m_axis_tdata;
                selected_valid = bp_m_axis_tvalid;
            end
            3'b100: begin
                s_axis_tready = hp_s_axis_tready;
                selected_data = hp_m_axis_tdata;
                selected_valid = hp_m_axis_tvalid;
            end
            default: ;
        endcase
    end

    // An output beat already offered to the receiver survives a mode change.
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            m_axis_tdata  <= '0;
            m_axis_tvalid <= 1'b0;
        end else if (output_available) begin
            m_axis_tvalid <= selected_valid;
            if (selected_valid)
                m_axis_tdata <= selected_data;
        end
    end
endmodule
