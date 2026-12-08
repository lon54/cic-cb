function analyze_cic()
    % Run from the project directory after "make sim".
    fs = 3125;                 % MHz
    r = 16;
    stages = 7;
    fractional_bits = 8;
    warmup = 128;
    pass_edge = 27.410;
    stop_edge = 136.188;
    tones = [27, pass_edge, 137, 433, 866];

    % N cascaded length-R boxcar responses with unity DC gain.
    frequency = linspace(0, 1000, 1000001);
    response = cic_db(frequency, fs, r, stages);
    pass = linspace(0, pass_edge, 27411);
    ripple = -min(cic_db(pass, fs, r, stages));
    worst_stop = max(response(frequency >= stop_edge));
    crossing = fzero(@(f) cic_db(f, fs, r, stages) + 60, [pass_edge, 0.99*fs/r]);
    fprintf('CIC R=%d, N=%d, M=1; Fs=%.4f MHz; Fs_out=%.4f MHz\n', ...
            r, stages, fs, fs/r);
    fprintf('Passband 0 to %.3f MHz: droop %.3f dB\n', pass_edge, ripple);
    fprintf('-60 dB first crossing: %.6f MHz\n', crossing);
    fprintf('Worst gain on the 1 kHz grid from %.3f to 1000 MHz: %.6f dB\n', ...
            stop_edge, worst_stop);
    for f = tones
        alias = abs(mod(f + fs/(2*r), fs/r) - fs/(2*r));
        fprintf('%7.3f MHz: ideal %8.3f dB, output frequency %9.4f MHz\n', ...
                f, cic_db(f, fs, r, stages), alias);
    end
    assert(ripple <= 2 && worst_stop <= -60, 'CIC design misses the gain limits.');

    blue = [0.07, 0.34, 0.55];
    orange = [0.78, 0.30, 0.06];
    grey = [0.40, 0.43, 0.48];
    fig = figure('Visible', 'off', 'Color', 'white', ...
                 'Position', [100, 100, 950, 690], 'PaperPositionMode', 'auto');
    subplot(2, 1, 1);
    plot(frequency(1:10:end), response(1:10:end), 'Color', blue, 'LineWidth', 2);
    hold on;
    plot([stop_edge, 1000], [-60, -60], '--', 'Color', grey, 'LineWidth', 1);
    plot(tones, cic_db(tones, fs, r, stages), 'o', ...
         'Color', orange, 'MarkerFaceColor', orange, 'MarkerSize', 5);
    text(147, cic_db(137, fs, r, stages)+6, '137 MHz', 'Color', orange);
    text(438, cic_db(433, fs, r, stages)+6, '433 MHz', 'Color', orange);
    text(872, cic_db(866, fs, r, stages)+6, '866 MHz', 'Color', orange);
    style_grid();
    xlim([0, 1000]); ylim([-175, 3]);
    title(sprintf('CIC magnitude response, N = %d, R = %d', stages, r));
    xlabel('Input frequency (MHz)'); ylabel('Gain (dB)');

    subplot(2, 1, 2);
    zoom_frequency = linspace(0, 32, 2000);
    plot(zoom_frequency, cic_db(zoom_frequency, fs, r, stages), ...
         'Color', blue, 'LineWidth', 2);
    hold on;
    plot([0, pass_edge], [-2, -2], '--', 'Color', grey);
    edge_gain = cic_db(pass_edge, fs, r, stages);
    plot(pass_edge, edge_gain, 'o', 'Color', orange, 'MarkerFaceColor', orange);
    text(pass_edge-0.8, edge_gain+0.52, sprintf('%.3f MHz, %.2f dB', pass_edge, edge_gain), ...
         'Color', orange, 'HorizontalAlignment', 'right');
    style_grid();
    xlim([0, 32]); ylim([-2.2, 0.1]);
    title('Passband detail');
    xlabel('Input frequency (MHz)'); ylabel('Gain (dB)');
    print(fig, 'build/cic_response.png', '-dpng', '-r150');
    close(fig);

    input_codes = load('build/stimulus/mixed.txt');
    output_codes = dlmread('build/mixed_output.csv', ',', 1, 0);
    fig = figure('Visible', 'off', 'Color', 'white', ...
                 'Position', [100, 100, 950, 690], 'PaperPositionMode', 'auto');
    subplot(2, 1, 1);
    spectrum(input_codes(warmup+1:end), fs, blue, orange, [27, 433, 866]);
    xlim([0, 1000]);
    title('Input samples with wideband noise');
    subplot(2, 1, 2);
    spectrum(output_codes(warmup/r+1:end, 2) / 2^fractional_bits, fs/r, blue, orange, 27);
    xlim([0, fs/(2*r)]);
    title('RTL output samples after CIC decimation');
    print(fig, 'build/cic_spectra.png', '-dpng', '-r150');
    close(fig);
end

function gain = cic_db(f, fs, r, stages)
    w = pi*f/fs;
    ratio = ones(size(w));
    nonzero = w ~= 0;
    ratio(nonzero) = abs(sin(r*w(nonzero)) ./ (r*sin(w(nonzero))));
    gain = 20*stages*log10(max(ratio, 1e-15));
end

function spectrum(samples, fs, color, marker_color, tone_frequencies)
    count = numel(samples);
    last_bin = floor(count/2);
    bins = abs(fft(samples)) / count / 32768;
    bins = bins(1:last_bin+1);
    bins(2:end) = 2*bins(2:end);
    if mod(count, 2) == 0
        bins(end) = bins(end)/2;
    end
    amplitude_db = 20*log10(max(bins, 1e-12));
    plot((0:last_bin)*fs/count, amplitude_db, 'Color', color, 'LineWidth', 0.8);
    hold on;
    for f = tone_frequencies
        amplitude = amplitude_db(round(f*count/fs) + 1);
        plot(f, amplitude, 'o', 'Color', marker_color, 'MarkerFaceColor', marker_color);
        text(f, amplitude+6, sprintf('%g MHz', f), 'Color', marker_color, ...
             'HorizontalAlignment', 'center');
    end
    ylim([-125, 0]); style_grid();
    xlabel('Frequency (MHz)'); ylabel('Amplitude (dBFS)');
end

function style_grid()
    ax = gca;
    ink = [0.12, 0.14, 0.17];
    set(ax, 'Color', 'white', 'XColor', ink, 'YColor', ink, ...
        'GridColor', [0.80, 0.83, 0.87], 'GridAlpha', 1);
    set([get(ax, 'Title'), get(ax, 'XLabel'), get(ax, 'YLabel')], 'Color', ink);
    grid on;
end
