`timescale 1ps/1fs
module tb_axis_filter_bank;
    localparam time HALF_CYCLE = 160;
    localparam time SPI_HALF_CYCLE = 2093;
    localparam real FS_MHZ = 3125.0;
    localparam real TAU = 6.283185307179586;
    localparam int STAGES = 7, R = 16, FRACTION_BITS = 8;
    localparam int TAPS = STAGES * (R - 1) + 1;
    localparam int TRIM = STAGES * $clog2(R) - FRACTION_BITS;
    localparam int WARMUP = 128, MEASUREMENT_SAMPLES = 50000;
    localparam int MAX_OUTPUTS = (WARMUP + MEASUREMENT_SAMPLES) / R;

    bit aclk = 1'b0;
    always #HALF_CYCLE aclk = ~aclk;

    bit aresetn = 1'b0;
    bit spi_cs_n = 1'b1, spi_sck = 1'b0, spi_mosi = 1'b0;
    logic signed [15:0] s_axis_tdata = '0;
    bit s_axis_tvalid = 1'b0;
    logic s_axis_tready;
    logic signed [23:0] m_axis_tdata;
    logic m_axis_tvalid, m_axis_tready;
    logic [2:0] filter_enable;
    logic signed [15:0] bp_s_axis_tdata, hp_s_axis_tdata;
    logic signed [23:0] bp_m_axis_tdata, hp_m_axis_tdata;
    logic bp_s_axis_tvalid, bp_s_axis_tready, bp_m_axis_tvalid, bp_m_axis_tready;
    logic hp_s_axis_tvalid, hp_s_axis_tready, hp_m_axis_tvalid, hp_m_axis_tready;

    axis_filter_bank dut (.*);
    axis_test_filter #(.OFFSET(24'sd1)) bp (
        .aclk, .aresetn(filter_enable[1]),
        .s_axis_tdata(bp_s_axis_tdata), .s_axis_tvalid(bp_s_axis_tvalid),
        .s_axis_tready(bp_s_axis_tready),
        .m_axis_tdata(bp_m_axis_tdata), .m_axis_tvalid(bp_m_axis_tvalid),
        .m_axis_tready(bp_m_axis_tready)
    );
    axis_test_filter #(.OFFSET(-24'sd1)) hp (
        .aclk, .aresetn(filter_enable[2]),
        .s_axis_tdata(hp_s_axis_tdata), .s_axis_tvalid(hp_s_axis_tvalid),
        .s_axis_tready(hp_s_axis_tready),
        .m_axis_tdata(hp_m_axis_tdata), .m_axis_tvalid(hp_m_axis_tvalid),
        .m_axis_tready(hp_m_axis_tready)
    );

    bit manual_ready = 1'b1, use_stalls = 1'b0;
    int clock_count = 0;
    always @(negedge aclk) clock_count <= clock_count + 1;
    assign m_axis_tready = use_stalls ? (clock_count % 97 >= 37) : manual_ready;

    bit check_lp = 1'b0;
    bit was_held = 1'b0;
    logic signed [23:0] held_data;
    int stall_count = 0, input_stall_count = 0, total_checked = 0;
    int input_count, expected_count, output_count, newest;
    int taps [0:TAPS-1], next_taps [0:TAPS-1];
    logic signed [15:0] history [0:TAPS-1];
    logic signed [23:0] expected [0:MAX_OUTPUTS-1], actual [0:MAX_OUTPUTS-1];

    // The reference is a direct FIR with the R-point moving average convolved
    // with itself STAGES times. It has no integrators or combs.
    task automatic build_reference;
        for (int tap = 0; tap < TAPS; tap++)
            taps[tap] = (tap == 0) ? 1 : 0;
        for (int stage = 0; stage < STAGES; stage++) begin
            for (int tap = 0; tap < TAPS; tap++) begin
                next_taps[tap] = 0;
                for (int k = 0; k < R && k <= tap; k++)
                    next_taps[tap] += taps[tap-k];
            end
            for (int tap = 0; tap < TAPS; tap++)
                taps[tap] = next_taps[tap];
        end
    endtask

    always @(posedge aclk) begin : scoreboard
        longint signed sum;
        int index;
        if (!aresetn) begin
            was_held = 1'b0;
        end else begin
            if (was_held && (m_axis_tvalid !== 1'b1 || m_axis_tdata !== held_data))
                $fatal(1, "AXI output changed while stalled");
            was_held = m_axis_tvalid && !m_axis_tready;
            held_data = m_axis_tdata;
            if (was_held)
                stall_count++;
            if (s_axis_tvalid && !s_axis_tready)
                input_stall_count++;

            if (check_lp && s_axis_tvalid && s_axis_tready) begin
                history[newest] = s_axis_tdata;
                input_count++;
                if (input_count % R == 0) begin
                    sum = 0;
                    index = newest;
                    for (int tap = 0; tap < TAPS; tap++) begin
                        sum += 64'(history[index]) * 64'(taps[tap]);
                        index = (index == 0) ? TAPS-1 : index-1;
                    end
                    if (expected_count >= MAX_OUTPUTS)
                        $fatal(1, "Reference buffer overflow");
                    expected[expected_count] = 24'(sum >>> TRIM);
                    expected_count++;
                end
                newest = (newest == TAPS-1) ? 0 : newest+1;
            end
            if (check_lp && m_axis_tvalid && m_axis_tready) begin
                if (output_count >= expected_count)
                    $fatal(1, "Unexpected output beat %0d", output_count);
                if (m_axis_tdata !== expected[output_count])
                    $fatal(1, "Output %0d: got %0d, expected %0d",
                           output_count, m_axis_tdata, expected[output_count]);
                actual[output_count] = m_axis_tdata;
                output_count++;
                total_checked++;
            end
        end
    end

    // Send 1–9 bits and check that the mode updates only after CS_N rises.
    task automatic spi_frame(input logic [8:0] bits, input int size,
                             input logic [2:0] expected_enable);
        logic [2:0] old_enable;
        old_enable = filter_enable;
        spi_cs_n = 1'b0;
        #SPI_HALF_CYCLE;
        for (int bit_index = size-1; bit_index >= 0; bit_index--) begin
            spi_mosi = bits[bit_index];
            #SPI_HALF_CYCLE;
            spi_sck = 1'b1;
            #SPI_HALF_CYCLE;
            spi_sck = 1'b0;
        end
        #SPI_HALF_CYCLE;
        if (filter_enable !== old_enable)
            $fatal(1, "Mode changed before the end of the SPI frame");
        spi_cs_n = 1'b1;
        #SPI_HALF_CYCLE;
        if (filter_enable !== expected_enable)
            $fatal(1, "SPI frame %h/%0d bits: got mode %b, expected %b",
                   bits, size, filter_enable, expected_enable);
    endtask

    task automatic send_sample(input logic signed [15:0] sample);
        @(negedge aclk);
        s_axis_tdata = sample;
        s_axis_tvalid = 1'b1;
        do @(posedge aclk); while (!s_axis_tready);
    endtask

    task automatic stop_input;
        @(negedge aclk);
        s_axis_tvalid = 1'b0;
    endtask

    task automatic expect_output(input logic signed [23:0] value);
        do @(posedge aclk); while (!(m_axis_tvalid && m_axis_tready));
        if (m_axis_tdata !== value)
            $fatal(1, "Multiplexed output: got %0d, expected %0d", m_axis_tdata, value);
    endtask

    task automatic check_switching;
        if (s_axis_tready !== 1'b0 || m_axis_tvalid !== 1'b0 || filter_enable !== 3'b000)
            $fatal(1, "Bank must start in idle mode");
        spi_frame(9'h002, 8, 3'b010);
        spi_frame(9'h0a1, 8, 3'b010);  // Undefined opcode.
        spi_frame(9'h001, 7, 3'b010);  // Truncated frame.
        spi_frame(9'h101, 9, 3'b010);  // Extra bit.
        @(negedge aclk);
        manual_ready = 1'b0;
        send_sample(-16'sd123);
        stop_input();
        do @(negedge aclk); while (m_axis_tvalid !== 1'b1);

        // A beat from BP is held at the bank output while HP is selected.
        spi_frame(9'h003, 8, 3'b100);
        send_sample(16'sd456);
        stop_input();
        manual_ready = 1'b1;
        expect_output(-24'sd31487);
        expect_output(24'sd116735);
        @(negedge aclk);
        if (m_axis_tvalid !== 1'b0)
            $fatal(1, "Duplicate output on filter switch");
        spi_frame(9'h000, 8, 3'b000);
    endtask

    task automatic start_lp(input bit stalls);
        spi_frame(9'h001, 8, 3'b001);
        @(negedge aclk);
        input_count = 0;
        expected_count = 0;
        output_count = 0;
        newest = 0;
        for (int tap = 0; tap < TAPS; tap++)
            history[tap] = '0;
        check_lp = 1'b1;
        use_stalls = stalls;
    endtask

    task automatic finish_lp(input int samples);
        stop_input();
        use_stalls = 1'b0;
        repeat (STAGES * 2 + 5) @(negedge aclk);
        if (input_count != samples || output_count != samples / R)
            $fatal(1, "%0d samples in, %0d out, expected %0d in and %0d out",
                   input_count, output_count, samples, samples / R);
        check_lp = 1'b0;
        spi_frame(9'h000, 8, 3'b000);
    endtask

    task automatic check_limits;
        start_lp(1'b1);
        for (int n = 0; n < 128; n++)
            send_sample(n == 0 ? 16'sd32767 : 16'sd0);
        for (int n = 0; n < 128; n++)
            send_sample(16'sh8000);
        for (int n = 0; n < 128; n++)
            send_sample(16'sd32767);
        for (int n = 0; n < 7; n++)
            send_sample(-16'sd3);
        finish_lp(391);
        if (actual[15] !== 24'sh800000 || actual[23] !== 24'sh7fff00)
            $fatal(1, "Incorrect steady-state value at the signed input limits");
    endtask

    task automatic capture_file(input string name, input bit stalls);
        int input_file, sample, csv;
        input_file = $fopen({"build/stimulus/", name, ".txt"}, "r");
        if (input_file == 0)
            $fatal(1, "Missing input waveform %s", name);
        start_lp(stalls);
        for (int n = 0; n < WARMUP + MEASUREMENT_SAMPLES; n++) begin
            if ($fscanf(input_file, "%d", sample) != 1)
                $fatal(1, "Could not read sample %0d of %s", n, name);
            if (sample < -32768 || sample > 32767)
                $fatal(1, "Stimulus out of range at sample %0d of %s", n, name);
            if (stalls && n % 11 == 0) begin
                stop_input();
                repeat (3) @(negedge aclk);
            end
            send_sample(16'(sample));
        end
        $fclose(input_file);
        finish_lp(WARMUP + MEASUREMENT_SAMPLES);
        if (name == "mixed") begin
            csv = $fopen("build/mixed_output.csv", "w");
            if (csv == 0)
                $fatal(1, "Could not write mixed_output.csv");
            $fdisplay(csv, "input_index,output_code");
            for (int n = 0; n < output_count; n++)
                $fdisplay(csv, "%0d,%0d", (n+1)*R-1, actual[n]);
            $fclose(csv);
        end
    endtask

    // Fit sine, cosine and DC after the startup transient. The original
    // frequency also gives the correct phase at the undersampled time indices.
    function automatic real tone_gain_db(input real frequency_mhz);
        int output_code;
        real c, s, y, angle, samples;
        real sum_c, sum_s, sum_y, cc, ss, cs, yc, ys;
        real det, a, b, amplitude;
        sum_c = 0.0;
        sum_s = 0.0;
        sum_y = 0.0;
        cc = 0.0;
        ss = 0.0;
        cs = 0.0;
        yc = 0.0;
        ys = 0.0;
        for (int k = WARMUP/R; k < output_count; k++) begin
            angle = TAU * frequency_mhz / FS_MHZ * ((k+1)*R-1);
            c = $cos(angle);
            s = $sin(angle);
            output_code = 32'(actual[k]);
            y = real'(output_code) / (1 << FRACTION_BITS);
            sum_c += c;
            sum_s += s;
            sum_y += y;
            cc += c * c;
            ss += s * s;
            cs += c * s;
            yc += y * c;
            ys += y * s;
        end
        samples = real'(output_count - WARMUP/R);
        cc -= sum_c * sum_c / samples;
        ss -= sum_s * sum_s / samples;
        cs -= sum_c * sum_s / samples;
        yc -= sum_y * sum_c / samples;
        ys -= sum_y * sum_s / samples;
        det = cc * ss - cs * cs;
        a = (ss * yc - cs * ys) / det;
        b = (cc * ys - cs * yc) / det;
        amplitude = $sqrt(a*a + b*b);
        return (amplitude > 0.0) ? 20.0 * $log10(amplitude / 24000.0) : -300.0;
    endfunction

    task automatic check_tone(input string name, input real frequency_mhz);
        real measured, theory, ratio;
        capture_file(name, 1'b0);
        measured = tone_gain_db(frequency_mhz);
        ratio = $sin(0.5 * TAU * frequency_mhz * R / FS_MHZ)
                / (R * $sin(0.5 * TAU * frequency_mhz / FS_MHZ));
        theory = 20.0 * STAGES * $log10((ratio < 0.0) ? -ratio : ratio);
        $display("%7.3f MHz: RTL %8.3f dB, ideal CIC %8.3f dB",
                 frequency_mhz, measured, theory);
        if (frequency_mhz <= 27.410) begin
            if (measured < -2.0 || measured > 0.0 ||
                measured < theory-0.02 || measured > theory+0.02)
                $fatal(1, "Passband gain failed at %f MHz", frequency_mhz);
        end else if (measured > -60.0) begin
            $fatal(1, "Stopband rejection failed at %f MHz", frequency_mhz);
        end
    endtask

    initial begin : run_tests
        bit dump_short;
        dump_short = $test$plusargs("vcd_short");
        if (dump_short) begin
            $dumpfile("build/filter_bank_short.vcd");
            $dumpvars(0, tb_axis_filter_bank);
        end else if ($test$plusargs("vcd")) begin
            $dumpfile("build/filter_bank.vcd");
            $dumpvars(1, tb_axis_filter_bank, dut, dut.low_pass, dut.spi);
        end
        build_reference();
        repeat (6) @(negedge aclk);
        aresetn = 1'b1;
        check_switching();
        check_limits();
        if (dump_short)
            $dumpoff;
        capture_file("mixed", 1'b1);
        check_tone("tone_27", 27.0);
        check_tone("tone_edge", 27.410);
        // Use the first integer MHz inside the calculated stopband.
        check_tone("tone_stop", 137.0);
        check_tone("tone_433", 433.0);
        check_tone("tone_866", 866.0);
        if (stall_count == 0 || input_stall_count == 0)
            $fatal(1, "Backpressure was not exercised");
        $display("PASS: %0d CIC outputs bit-exact, %0d output and %0d input stall cycles",
                 total_checked, stall_count, input_stall_count);
        $finish;
    end

    initial begin
        #1_000_000_000;
        $fatal(1, "Watchdog timeout");
    end
endmodule
