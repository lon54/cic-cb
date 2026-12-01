`timescale 1ps/1fs
module axis_test_filter #(
    parameter logic signed [23:0] OFFSET = 24'sd0
) (
    input  logic               aclk,
    input  logic               aresetn,
    input  logic signed [15:0] s_axis_tdata,
    input  logic               s_axis_tvalid,
    output logic               s_axis_tready,
    output logic signed [23:0] m_axis_tdata,
    output logic               m_axis_tvalid,
    input  logic               m_axis_tready
);
    assign s_axis_tready = aresetn && (!m_axis_tvalid || m_axis_tready);

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            m_axis_tvalid <= 1'b0;
            m_axis_tdata <= '0;
        end else if (s_axis_tready) begin
            m_axis_tvalid <= s_axis_tvalid;
            if (s_axis_tvalid)
                m_axis_tdata <= (24'(s_axis_tdata) <<< 8) + OFFSET;
        end
    end
endmodule
