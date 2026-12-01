module cic_decimator #(
    parameter int INPUT_WIDTH     = 16,
    parameter int STAGES          = 5,
    parameter int DECIMATION_LOG2 = 4,
    parameter int FRACTION_BITS   = 8
) (
    input  logic                                     aclk,
    input  logic                                     aresetn,
    input  logic signed [INPUT_WIDTH-1:0]            s_axis_tdata,
    input  logic                                     s_axis_tvalid,
    output logic                                     s_axis_tready,
    output logic signed [INPUT_WIDTH+FRACTION_BITS-1:0] m_axis_tdata,
    output logic                                     m_axis_tvalid,
    input  logic                                     m_axis_tready
);
    // M = 1, R = 2**DECIMATION_LOG2. DC gain = R**STAGES.
    localparam int GROWTH       = STAGES * DECIMATION_LOG2;
    localparam int ACC_WIDTH    = INPUT_WIDTH + GROWTH;
    localparam int OUTPUT_WIDTH = INPUT_WIDTH + FRACTION_BITS;
    localparam int PHASE_WIDTH  = DECIMATION_LOG2 > 0 ? DECIMATION_LOG2 : 1;
    localparam logic [PHASE_WIDTH-1:0] LAST_PHASE =
        DECIMATION_LOG2 > 0 ? {PHASE_WIDTH{1'b1}} : '0;

    logic signed [ACC_WIDTH-1:0] integrator [0:STAGES-1];
    logic signed [ACC_WIDTH-1:0] comb_delay [0:STAGES-1];
    logic signed [ACC_WIDTH-1:0] comb_data [0:STAGES-1];
    logic [STAGES-1:0] integrator_valid, comb_valid;
    logic [PHASE_WIDTH-1:0] phase;
    logic advance, decim_strobe;

    assign m_axis_tvalid = comb_valid[STAGES-1];
    assign advance = !m_axis_tvalid || m_axis_tready;
    assign s_axis_tready = aresetn && advance;
    assign decim_strobe = integrator_valid[STAGES-1] && (phase == LAST_PHASE);

    if (GROWTH >= FRACTION_BITS) begin : gen_trim
        assign m_axis_tdata = OUTPUT_WIDTH'(comb_data[STAGES-1] >>> (GROWTH - FRACTION_BITS));
    end else begin : gen_extend
        assign m_axis_tdata = OUTPUT_WIDTH'(comb_data[STAGES-1]) <<< (FRACTION_BITS - GROWTH);
    end

    // Each stage takes the previous stage's registered sample when its valid is high.
    // The accumulator and comb arithmetic wraps modulo 2**ACC_WIDTH.
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            integrator_valid <= '0;
            comb_valid <= '0;
            phase <= '0;
            for (int stage = 0; stage < STAGES; stage++) begin
                integrator[stage] <= '0;
                comb_delay[stage] <= '0;
                comb_data[stage] <= '0;
            end
        end else if (advance) begin
            integrator_valid[0] <= s_axis_tvalid;
            if (s_axis_tvalid)
                integrator[0] <= integrator[0] + ACC_WIDTH'(s_axis_tdata);

            for (int stage = 1; stage < STAGES; stage++) begin
                integrator_valid[stage] <= integrator_valid[stage-1];
                if (integrator_valid[stage-1])
                    integrator[stage] <= integrator[stage] + integrator[stage-1];
            end

            if (integrator_valid[STAGES-1])
                phase <= decim_strobe ? '0 : phase + 1'b1;

            comb_valid[0] <= decim_strobe;
            if (decim_strobe) begin
                comb_data[0] <= integrator[STAGES-1] - comb_delay[0];
                comb_delay[0] <= integrator[STAGES-1];
            end

            for (int stage = 1; stage < STAGES; stage++) begin
                comb_valid[stage] <= comb_valid[stage-1];
                if (comb_valid[stage-1]) begin
                    comb_data[stage] <= comb_data[stage-1] - comb_delay[stage];
                    comb_delay[stage] <= comb_data[stage-1];
                end
            end
        end
    end
endmodule
