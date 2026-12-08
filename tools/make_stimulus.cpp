#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace {
constexpr double sample_rate_mhz = 3125.0;
constexpr double tau = 6.2831853071795864769;
constexpr int measurement_samples = 50000;
constexpr int sample_count = 128 + measurement_samples;
constexpr int tone_amplitude = 24000;

double tone(double frequency_mhz, int sample) {
    return std::sin(tau * frequency_mhz / sample_rate_mhz * sample);
}

template <class Waveform>
void write_waveform(const std::filesystem::path& directory, const std::string& name,
                    Waveform waveform) {
    const auto path = directory / (name + ".txt");
    std::ofstream output(path);
    for (int sample = 0; sample < sample_count; ++sample) {
        const long value = std::lround(waveform(sample));
        if (value < -32768 || value > 32767)
            throw std::runtime_error("16-bit sample clipped in " + name);
        output << value << '\n';
    }
    if (!output)
        throw std::runtime_error("Cannot write " + path.string());
}

std::vector<double> band_limited_noise() {
    // Random phase in each of 250 frequency bins spread across (0, 1000] MHz.
    // The DFT grid is coherent with the input capture after warmup.
    constexpr int bands = 250;
    constexpr int bins_per_band = 64;
    std::mt19937 random(27000);
    std::vector<double> noise(sample_count, 0.0);
    for (int band = 0; band < bands; ++band) {
        int bin = 1 + band * bins_per_band + (random() % bins_per_band);
        if (bin == 432 || bin == 6928 || bin == 13856)
            ++bin;
        const double omega = tau * bin / measurement_samples;
        const double phase = tau * std::generate_canonical<double, 32>(random);
        const double rotation_re = std::cos(omega);
        const double rotation_im = std::sin(omega);
        double re = std::cos(phase);
        double im = std::sin(phase);
        for (double& value : noise) {
            value += re;
            const double next_re = re * rotation_re - im * rotation_im;
            im = re * rotation_im + im * rotation_re;
            re = next_re;
        }
    }

    double peak = 0.0;
    for (double value : noise)
        peak = std::max(peak, std::abs(value));
    for (double& value : noise)
        value *= 6000.0 / peak;
    return noise;
}
}  // namespace

int main(int argc, char* argv[]) {
    if (argc != 2) {
        std::cerr << "Usage: make_stimulus OUTPUT_DIR\n";
        return 2;
    }
    try {
        const std::filesystem::path directory(argv[1]);
        std::filesystem::create_directories(directory);
        const auto noise = band_limited_noise();
        write_waveform(directory, "mixed", [&](int sample) {
            return 7000.0 * (tone(27.0, sample) + tone(433.0, sample)
                            + tone(866.0, sample)) + noise[sample];
        });
        for (const auto& stimulus : {std::pair{"tone_27", 27.0},
                                     std::pair{"tone_edge", 27.410},
                                     std::pair{"tone_stop", 137.0},
                                     std::pair{"tone_433", 433.0},
                                     std::pair{"tone_866", 866.0}}) {
            write_waveform(directory, stimulus.first, [&](int sample) {
                return tone_amplitude * tone(stimulus.second, sample);
            });
        }
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
