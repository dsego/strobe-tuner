// Copyright (C) 2026  Davorin Šego

// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version.

// This program is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
// more details.

// You should have received a copy of the GNU General Public License along
// with this program.  If not, see <http://www.gnu.org/licenses/>.


#+build !js
package core

import "core:log"
import "core:math"
import "core:testing"


// The phase and amplitude of the reference frequency in the screen from above
scope_test_fundamental :: proc(heights: []f32) -> (phase: f64, amp: f64) {
    dft: SingleFreqDFT
    defer destroy_dft(&dft)
    set_dft_freq(&dft, SCOPE_PERIODS / f32(len(heights)), flat_window(len(heights)))

    bin := scope_bin(&dft, heights)

    // a sine at phase 0 comes out at -90°
    return wrap_phase(math.atan2(imag(bin), real(bin)) + math.PI / 2), abs(bin)
}

scope_test_sine :: proc(samples: []f32, freq_hz: f64, clock: i64) {
    for &sample, i in samples {
        sample = f32(math.sin(math.TAU * freq_hz * f64(clock + i64(i)) / DEFAULT_SAMPLE_RATE))
    }
}

SCOPE_TEST_FRAME :: DEFAULT_SAMPLE_RATE / 60

// White noise for the tests, a sample of it between -1 and 1, the same noise every run from the same state. A
// xorshift: the shifts and XORs scramble the state into the next number, evenly spread over a u32.
test_noise :: proc(state: ^u32) -> f32 {
    state^ ~= state^ << 13
    state^ ~= state^ >> 17
    state^ ~= state^ << 5
    return 2 * f32(state^) / f32(max(u32)) - 1
}

// The screen of the scope display type
scope_test_init :: proc(freq_hz: f64) -> Scope {
    scope := init_scope(488, 240)
    set_scope_freq(&scope, freq_hz)
    return scope
}

// The same for the tests that hand the beam its samples themselves, past the scope's filters. Without the period
// average: it would draw them half a period earlier for a delay they didn't go through, see filter_delay.
scope_test_beam :: proc(freq_hz: f64) -> Scope {
    scope := init_scope(488, 240)
    scope.rumble_periods = 0
    set_scope_freq(&scope, freq_hz)
    return scope
}

// Which way a circle's petals point out of the ring, twice the angle anticlockwise on the screen from the
// right. A sine's two petals are half a turn apart, at twice their angle they point the same way. From the
// newest turn of a line's points, as long apart in time.
scope_test_petals_angle :: proc(scope: ^Scope, points: [][2]f32) -> f64 {
    turn := int(f64(len(points)) / scope_trace_sweeps(scope))

    petals: [2]f64
    for point in points[len(points) - turn:] {
        x, y := f64(point.x) - 0.5, f64(point.y) - 0.5
        radius := math.sqrt(x * x + y * y)
        angle := math.atan2(-y, x)
        petals += (radius - SCOPE_CIRCLE_REACH * SCOPE_CIRCLE_RING) * [2]f64{math.cos(2 * angle), math.sin(2 * angle)}
    }
    return math.atan2(petals.y, petals.x)
}

@(test)
test_scope_in_tune_stands_still :: proc(t: ^testing.T) {
    // A7, 13.6 samples a period, where rounding to whole samples made the pattern shimmer
    FREQ :: 3520.0

    // The beam was in every column
    no_dark_columns :: proc(dwell: []f32) -> bool {
        for time in dwell {
            if time <= 0 do return false
        }
        return true
    }

    scope := scope_test_beam(FREQ)
    defer destroy_scope(&scope)

    samples: [SCOPE_TEST_FRAME]f32
    for frame in 0 ..< 60 {
        scope_test_sine(samples[:], FREQ, scope.sample_clock)
        clear_scope(&scope)
        sweep_samples(&scope, samples[:])
        heights, dwell := scope_from_above(&scope, .RAW_WAVEFORM)
        phase, amp := scope_test_fundamental(heights)
        testing.expectf(t, abs(phase) < 0.01, "frame %v: phase %v", frame, phase)
        testing.expectf(t, amp > 0.95, "frame %v: amp %v", frame, amp)
        testing.expectf(t, no_dark_columns(dwell), "frame %v: dark columns", frame)
    }
}

@(test)
test_scope_detuned_drifts :: proc(t: ^testing.T) {
    // Several periods a frame. A frame is shorter than the sweep of a low note and leaves a part of it dark.
    FREQ :: 440.0
    OFF_HZ :: 0.5

    scope := scope_test_beam(FREQ)
    defer destroy_scope(&scope)

    // The wave is ahead by the phase the note gained on the reference, in the middle of the frame
    samples: [SCOPE_TEST_FRAME]f32
    for _ in 0 ..< 90 {
        scope_test_sine(samples[:], FREQ + OFF_HZ, scope.sample_clock)
        clear_scope(&scope)
        sweep_samples(&scope, samples[:])
        heights, _ := scope_from_above(&scope, .RAW_WAVEFORM)
        phase, _ := scope_test_fundamental(heights)
        middle_s := (f64(scope.sample_clock) - SCOPE_TEST_FRAME / 2) / DEFAULT_SAMPLE_RATE
        expected := wrap_phase(math.TAU * OFF_HZ * middle_s)
        testing.expectf(t, abs(wrap_phase(phase - expected)) < 0.02, "phase %v, expected %v", phase, expected)
    }
}

@(test)
test_scope_fast_drift_washes_out :: proc(t: ^testing.T) {
    FREQ :: 880.0

    // Half a turn during the frame, from above the stripes keep sinc(0.5) of their contrast
    scope := scope_test_beam(FREQ)
    defer destroy_scope(&scope)

    samples: [SCOPE_TEST_FRAME]f32
    scope_test_sine(samples[:], FREQ + 30, 0)
    sweep_samples(&scope, samples[:])
    heights, _ := scope_from_above(&scope, .RAW_WAVEFORM)
    _, amp := scope_test_fundamental(heights)
    testing.expectf(t, abs(amp - 0.637) < 0.03, "amp %v", amp)

    // A full turn, nothing is left
    set_scope_freq(&scope, FREQ)
    scope_test_sine(samples[:], FREQ + 60, 0)
    sweep_samples(&scope, samples[:])
    heights, _ = scope_from_above(&scope, .RAW_WAVEFORM)
    _, amp = scope_test_fundamental(heights)
    testing.expectf(t, amp < 0.03, "amp %v", amp)
}

@(test)
test_scope_beam_is_continuous :: proc(t: ^testing.T) {
    // 12 samples a period exactly, the samples alone are 24 dots across the screen
    FREQ :: 4000.0

    // The first and the last lit row of a column of the screen, -1 for a dark column
    lit_rows :: proc(scope: ^Scope, column: int) -> (top: int, bottom: int) {
        top, bottom = -1, -1
        for row in 0 ..< scope.rows {
            if scope.screen[row * scope.columns + column] == 0 do continue
            if top < 0 {
                top = row
            }

            bottom = row
        }
        return
    }

    scope := scope_test_beam(FREQ)
    defer destroy_scope(&scope)

    samples: [SCOPE_TEST_FRAME]f32
    scope_test_sine(samples[:], FREQ, 0)
    sweep_samples(&scope, samples[:])

    // Lit in every column, and from one column to the next the beam is in the same rows or the ones next to them
    previous_top, previous_bottom := -1, -1
    for column in 0 ..< scope.columns {
        top, bottom := lit_rows(&scope, column)
        testing.expectf(t, top >= 0, "column %v is dark", column)
        if previous_top >= 0 {
            testing.expectf(
                t,
                top <= previous_bottom + 1 && bottom >= previous_top - 1,
                "a gap between the columns %v and %v",
                column - 1,
                column,
            )
        }
        previous_top, previous_bottom = top, bottom
    }

    heights, _ := scope_from_above(&scope, .RAW_WAVEFORM)
    phase, amp := scope_test_fundamental(heights)
    testing.expectf(t, abs(phase) < 0.01, "phase %v", phase)
    testing.expectf(t, amp > 0.95, "amp %v", amp)
}

@(test)
test_scope_height_follows_loudness :: proc(t: ^testing.T) {
    // A note SCOPE_LOUD_DBFS loud fills the screen, half the range quieter half of it, louder still no more,
    // and the room's hiss far under it lies flat. The same on the lamp's screen, without persistence and in
    // the average.
    FREQ :: 220.0

    View :: enum {
        LAMP, // the screen fading over a persistence
        NEWEST_SWEEP, // without persistence
        AVERAGE, // the scope view's
    }

    // How high the note's peak is drawn, 1 is the full height
    height :: proc(view: View, peak_dbfs: f32) -> f32 {
        scope := scope_test_init(FREQ)
        defer destroy_scope(&scope)

        switch view {
        case .LAMP:
            scope.persistence_s = 18 / FREQ
        case .NEWEST_SWEEP:
        case .AVERAGE:
            scope.persistence_s = 18 / FREQ
            scope.average_sweeps = true
        }

        amp := math.pow(10, peak_dbfs / 20)
        samples: [SCOPE_TEST_FRAME]f32
        for _ in 0 ..< 30 {
            scope_test_sine(samples[:], FREQ, scope.sample_clock)
            for &sample in samples {
                sample *= amp
            }

            audio_capture_write(&scope, samples[:])
            update_scope(&scope)
        }
        return amp / scope.level
    }

    half := f32(SCOPE_LOUD_DBFS - SCOPE_LOUDNESS_RANGE_DB / 2)
    for view in View {
        loud := height(view, SCOPE_LOUD_DBFS)
        testing.expectf(t, abs(loud - 1) < 0.01, "%v loud: %v high", view, loud)

        quieter := height(view, half)
        testing.expectf(t, abs(quieter - 0.5) < 0.01, "%v %v dBFS: %v high", view, half, quieter)

        louder := height(view, 0)
        testing.expectf(t, abs(louder - 1) < 0.01, "%v full scale: %v high", view, louder)

        hiss := height(view, SCOPE_LOUD_DBFS - SCOPE_LOUDNESS_RANGE_DB - 10)
        testing.expectf(t, hiss <= SCOPE_MIN_HEIGHT + 0.001, "%v hiss: %v high", view, hiss)
    }
}

@(test)
test_scope_lowpass :: proc(t: ^testing.T) {
    // 16 samples a twelfth of a period exactly, the averages cancel the 12th partial
    FREQ :: 250.0

    // The fundamental and the 12th partial of a wave with both, the 12th half as high
    sweep_partials :: proc(lowpass: bool) -> (partials: [2]ScopePartial) {
        scope := scope_test_beam(FREQ)
        defer destroy_scope(&scope)
        scope.lowpass = lowpass

        samples, partial: [SCOPE_TEST_FRAME]f32
        for _ in 0 ..< 30 {
            scope_test_sine(samples[:], FREQ, scope.sample_clock)
            scope_test_sine(partial[:], 12 * FREQ, scope.sample_clock)
            for &sample, index in samples {
                sample += 0.5 * partial[index]
            }
            if lowpass {
                lowpass_samples(&scope.lowpass_filter, samples[:])
            }

            clear_scope(&scope)
            sweep_samples(&scope, samples[:])
        }
        scope_partials(&scope, []int{SCOPE_PERIODS, 12 * SCOPE_PERIODS}, partials[:])
        return
    }

    off := sweep_partials(false)
    on := sweep_partials(true)
    testing.expectf(t, off[1].level / off[0].level > 0.2, "off: 12th partial %v", off[1].level / off[0].level)
    testing.expectf(t, on[1].level / on[0].level < 0.02, "on: 12th partial %v", on[1].level / on[0].level)

    // Drawn as much earlier as it's delayed, the fundamental stays where it was
    moved := wrap_phase(on[0].phase - off[0].phase)
    testing.expectf(t, abs(moved) < 0.02, "the fundamental moved %v", moved)
}

@(test)
test_scope_persistence :: proc(t: ^testing.T) {
    FREQ :: 220.0

    scope := scope_test_beam(FREQ)
    defer destroy_scope(&scope)
    scope.persistence_s = 0.05

    // A note, then silence: from above the lit half fades with the persistence instead of going dark
    samples: [SCOPE_TEST_FRAME]f32
    for _ in 0 ..< 30 {
        scope_test_sine(samples[:], FREQ, scope.sample_clock)
        sweep_samples(&scope, samples[:])
    }
    heights, _ := scope_from_above(&scope, .HALF_RECTIFIED)
    _, lit := scope_test_fundamental(heights)
    testing.expectf(t, abs(lit - 0.5) < 0.02, "lit %v", lit)

    for &sample in samples {
        sample = 0
    }
    for _ in 0 ..< 3 {
        sweep_samples(&scope, samples[:])
    }

    heights, _ = scope_from_above(&scope, .HALF_RECTIFIED)
    _, faded := scope_test_fundamental(heights)
    expected := 0.5 * math.exp(f64(-0.05 / 0.05))
    testing.expectf(t, abs(faded - expected) < 0.02, "faded %v, expected %v", faded, expected)
}

@(test)
test_scope_newest_sweep :: proc(t: ^testing.T) {
    // E2, two periods are 1165 samples and a frame 800. Without persistence a frame alone would leave a part
    // of the screen dark, the newest sweep is whole once there's one.
    FREQ :: 82.4

    dark_columns :: proc(dwell: []f32) -> (count: int) {
        for time in dwell {
            if time == 0 {
                count += 1
            }
        }
        return
    }

    scope := scope_test_init(FREQ)
    defer destroy_scope(&scope)

    samples: [SCOPE_TEST_FRAME]f32
    scope_test_sine(samples[:], FREQ, 0)
    audio_capture_write(&scope, samples[:])
    update_scope(&scope)
    heights, dwell := scope_from_above(&scope, .RAW_WAVEFORM)
    testing.expectf(t, dark_columns(dwell) > 100, "first frame: %v dark columns", dark_columns(dwell))

    // The next frame completes it: lit all across, in tune, and exactly one sweep of the samples drawn
    scope_test_sine(samples[:], FREQ, SCOPE_TEST_FRAME)
    audio_capture_write(&scope, samples[:])
    update_scope(&scope)
    heights, dwell = scope_from_above(&scope, .RAW_WAVEFORM)
    testing.expectf(t, dark_columns(dwell) == 0, "second frame: %v dark columns", dark_columns(dwell))

    // The AC coupling leads by a degree or so at a low note
    phase, amp := scope_test_fundamental(heights)
    testing.expectf(t, abs(phase) < 0.05, "phase %v", phase)
    testing.expectf(t, amp > 0.95, "amp %v", amp)

    // Every sample leaves one of light on the screen
    light: f32 = 0
    for cell in scope.screen {
        light += cell
    }
    sweep := f32(math.ceil(1 / scope.step))
    testing.expectf(t, abs(light - sweep) <= 1, "light %v, a sweep is %v samples", light, sweep)
}

@(test)
test_scope_trace :: proc(t: ^testing.T) {
    // A sine's line reaches SCOPE_FILL's height both ways and spans the screen from one edge to the other without
    // starting over, the newest whole sweep, its points no further apart across than a cell and as long apart in
    // time
    FREQ :: 250.0

    scope := scope_test_init(FREQ)
    defer destroy_scope(&scope)

    samples: [SCOPE_TEST_FRAME]f32
    for _ in 0 ..< 2 {
        scope_test_sine(samples[:], FREQ, scope.sample_clock)
        audio_capture_write(&scope, samples[:])
        update_scope(&scope)
    }

    points: [dynamic][2]f32
    defer delete(points)
    scope_trace(&scope, &points)
    testing.expectf(t, len(points) >= int(1 / scope.step), "%v points", len(points))

    top, bottom, left, right: f32 = 1, 0, 1, 0
    for point in points {
        top, bottom = min(top, point.y), max(bottom, point.y)
        left, right = min(left, point.x), max(right, point.x)
    }
    testing.expectf(t, abs(top - 0.05) < 0.01 && abs(bottom - 0.95) < 0.01, "top %v, bottom %v", top, bottom)
    testing.expectf(t, left < 0.01 && right > 0.99, "left %v, right %v", left, right)

    wraps, uneven := 0, 0
    first_across := (points[1].x - points[0].x) * f32(scope.columns)
    for index in 1 ..< len(points) {
        across := (points[index].x - points[index - 1].x) * f32(scope.columns)
        if abs(across) > f32(scope.columns) / 2 {
            wraps += 1
        } else if across > 1 || abs(across - first_across) > 0.01 {
            uneven += 1
        }
    }
    testing.expectf(t, wraps == 0 && uneven == 0, "%v wraps, %v steps uneven", wraps, uneven)
}

@(test)
test_scope_average :: proc(t: ^testing.T) {
    // A sine in noise as loud as a third of it: the newest sweep's line is as noisy, the sweeps averaged over
    // 18 periods take out most of it
    FREQ :: 220.0
    AMP :: 0.5
    NOISE :: 0.3 // peak, uniform

    // How far the line is from the sine, the RMS of its points in samples
    off_sine :: proc(scope: ^Scope, points: [][2]f32) -> f64 {
        total: f64 = 0
        for point in points {
            value := (0.5 - f64(point.y)) / (0.5 * SCOPE_FILL) * f64(scope.level)
            sine := AMP * math.sin(math.TAU * SCOPE_PERIODS * f64(point.x))
            total += (value - sine) * (value - sine)
        }
        return math.sqrt(total / f64(len(points)))
    }

    newest := scope_test_init(FREQ)
    defer destroy_scope(&newest)

    averaged := scope_test_init(FREQ)
    defer destroy_scope(&averaged)
    averaged.persistence_s = 18 / FREQ
    averaged.average_sweeps = true

    state: u32 = 1
    samples: [SCOPE_TEST_FRAME]f32
    for _ in 0 ..< 60 {
        scope_test_sine(samples[:], FREQ, newest.sample_clock)
        for &sample in samples {
            sample = AMP * sample + NOISE * test_noise(&state)
        }
        for scope in ([]^Scope{&newest, &averaged}) {
            audio_capture_write(scope, samples[:])
            update_scope(scope)
        }
    }

    points: [dynamic][2]f32
    defer delete(points)
    scope_trace(&newest, &points)
    noisy := off_sine(&newest, points[:])
    scope_trace(&averaged, &points)
    clean := off_sine(&averaged, points[:])
    testing.expectf(t, noisy > 0.1, "newest sweep: %v off the sine", noisy)
    testing.expectf(t, clean < 0.04, "averaged: %v off the sine", clean)

    // Both scaled to how loud the noisy input is, the average's line under its peak
    testing.expectf(t, newest.level > AMP + 0.25, "newest sweep: level %v", newest.level)
    testing.expectf(t, abs(averaged.level - newest.level) < 0.01, "averaged: level %v", averaged.level)
}

@(test)
test_scope_average_lowpass :: proc(t: ^testing.T) {
    // An in tune sine through the low-pass, averaged: the line is the sine where it is, scaled to its peak. The
    // low-pass started over with every chunk once and dented it where each one began.
    FREQ :: 250.0

    scope := scope_test_init(FREQ)
    defer destroy_scope(&scope)
    scope.persistence_s = 18 / FREQ
    scope.average_sweeps = true
    scope.lowpass = true

    // Like after the input opened
    restart_beam(&scope)

    samples: [SCOPE_TEST_FRAME]f32
    for _ in 0 ..< 60 {
        scope_test_sine(samples[:], FREQ, scope.sample_clock)
        audio_capture_write(&scope, samples[:])
        update_scope(&scope)
    }

    points: [dynamic][2]f32
    defer delete(points)
    scope_trace(&scope, &points)

    // In rows, the AC coupling leads by about one
    worst: f64 = 0
    for point in points {
        expected := 0.5 - 0.5 * SCOPE_FILL * math.sin(math.TAU * SCOPE_PERIODS * f64(point.x))
        worst = max(worst, abs(f64(point.y) - expected) * f64(scope.rows))
    }
    testing.expectf(t, worst < 2, "%v rows off the sine", worst)
}

@(test)
test_scope_rumble_taken_out :: proc(t: ^testing.T) {
    // The last of a fading note, a sine with a rumble under it as high as the sine: the newest sweep's line rides
    // up and down on the rumble. With the average of the period around each sample taken out it stays on the sine,
    // where it's drawn without a rumble.
    FREQ :: 196.0 // G3, its period isn't whole samples
    RUMBLE_HZ :: 9.0
    AMP :: 0.05
    SETTLE_FRAMES :: 10 // the AC coupling's

    // How far the line gets from the sine over a second of frames, in the sine's heights
    furthest_off_sine :: proc(rumble_periods: int) -> f64 {
        scope := init_scope(488, 240)
        defer destroy_scope(&scope)

        scope.rumble_periods = rumble_periods
        set_scope_freq(&scope, FREQ)

        points: [dynamic][2]f32
        defer delete(points)

        furthest: f64
        samples, rumble: [SCOPE_TEST_FRAME]f32
        for frame in 0 ..< SETTLE_FRAMES + 60 {
            scope_test_sine(samples[:], FREQ, scope.sample_clock)
            scope_test_sine(rumble[:], RUMBLE_HZ, scope.sample_clock)
            for &sample, index in samples {
                sample = AMP * (sample + rumble[index])
            }
            audio_capture_write(&scope, samples[:])
            update_scope(&scope)
            if frame < SETTLE_FRAMES do continue

            scope_trace(&scope, &points)
            for point in points {
                value := (0.5 - f64(point.y)) / (0.5 * SCOPE_FILL) * f64(scope.level)
                sine := AMP * math.sin(math.TAU * SCOPE_PERIODS * f64(point.x))
                furthest = max(furthest, abs(value - sine) / AMP)
            }
        }
        return furthest
    }

    left_in := furthest_off_sine(0)
    taken_out := furthest_off_sine(1)
    log.infof("a %v Hz rumble under G3: the line %.3f of the sine's height off it, taken out %.3f", RUMBLE_HZ, left_in, taken_out)
    testing.expectf(t, left_in > 0.5, "the rumble left in: the line %v of the sine's height off it", left_in)
    testing.expectf(t, taken_out < 0.03, "the rumble taken out: the line %v of the sine's height off it", taken_out)
}

@(test)
test_scope_period_average_keeps_the_note :: proc(t: ^testing.T) {
    // A square wave's first partials come out of the period average as they went in, half a span later, its flat
    // tops flat: in tune, at a period that isn't whole samples and at one near the top of the range, and 20 cents
    // sharp
    PARTIALS :: 9
    SAMPLES :: DEFAULT_SAMPLE_RATE / 10

    // How far what comes out is from what went in at most, in the wave's heights
    furthest_off_the_wave :: proc(reference_hz, wave_hz: f64) -> f64 {
        average := ScopePeriodAverage {
            history = make([]f32, SCOPE_SWEEP_MAX_SAMPLES, context.temp_allocator),
        }
        set_period_average(&average, DEFAULT_SAMPLE_RATE / reference_hz)

        input, output: [SAMPLES]f32
        for &sample, index in input {
            angle := math.TAU * wave_hz * f64(index) / DEFAULT_SAMPLE_RATE
            for partial := 1; partial <= PARTIALS && f64(partial) * wave_hz < 0.45 * DEFAULT_SAMPLE_RATE; partial += 2 {
                sample += f32(math.sin(f64(partial) * angle) / f64(partial))
            }
        }
        output = input
        take_out_period_average(&average, output[:])

        middle := (average.length - 1) / 2
        height, furthest: f64
        for sample, index in input {
            height = max(height, abs(f64(sample)))
            if index < average.length do continue

            furthest = max(furthest, abs(f64(output[index]) - f64(input[index - middle])))
        }
        return furthest / height
    }

    for reference_hz in ([]f64{196, 3520}) {
        in_tune := furthest_off_the_wave(reference_hz, reference_hz)
        testing.expectf(t, in_tune < 0.02, "%v Hz in tune: %v of its height off", reference_hz, in_tune)

        sharp := furthest_off_the_wave(reference_hz, reference_hz * math.pow(2, 20.0 / 1200))
        log.infof("a square wave at %v Hz: %.4f of its height off in tune, %.4f 20 cents sharp", reference_hz, in_tune, sharp)
        testing.expectf(t, sharp < 0.04, "%v Hz 20 cents sharp: %v of its height off", reference_hz, sharp)
    }
}

@(test)
test_scope_lamp_on_the_loudness_scale :: proc(t: ^testing.T) {
    // From above, the lamp is the scope's fixed scale: a crest at the top of the screen is its brightest, 1,
    // and a trough at the bottom its darkest as it is, -1. A sine at SCOPE_LOUD_DBFS fills the height, half
    // rectified it lights 0 to 1 too. 24 dB quieter it's drawn at half the height and its crest lights half,
    // at a gain of 2 it's full again.
    FREQ :: 220.0
    QUIETER_DB :: 24

    highest_and_lowest :: proc(amplitude, gain: f32, shape: ScopeShape) -> (highest, lowest: f32) {
        scope := scope_test_init(FREQ)
        defer destroy_scope(&scope)
        scope.persistence_s = 18 / FREQ
        scope.height_gain = gain

        samples: [SCOPE_TEST_FRAME]f32
        for _ in 0 ..< 30 {
            scope_test_sine(samples[:], FREQ, scope.sample_clock)
            for &sample in samples {
                sample *= amplitude
            }
            audio_capture_write(&scope, samples[:])
            update_scope(&scope)
        }

        heights, _ := scope_from_above(&scope, shape)
        highest, lowest = heights[0], heights[0]
        for height in heights {
            highest, lowest = max(highest, height), min(lowest, height)
        }
        return
    }

    loud := f32(math.pow(10, f64(SCOPE_LOUD_DBFS) / 20))
    quiet := f32(math.pow(10, f64(SCOPE_LOUD_DBFS - QUIETER_DB) / 20))

    crest, trough := highest_and_lowest(loud, 1, .RAW_WAVEFORM)
    testing.expectf(t, abs(crest - 1) < 0.03 && abs(trough + 1) < 0.03, "as it is: crest %v, trough %v", crest, trough)

    crest, trough = highest_and_lowest(loud, 1, .HALF_RECTIFIED)
    testing.expectf(t, abs(crest - 1) < 0.03 && trough == 0, "half rectified: crest %v, trough %v", crest, trough)

    crest, _ = highest_and_lowest(quiet, 1, .HALF_RECTIFIED)
    testing.expectf(t, abs(crest - 0.5) < 0.03, "%v dB quieter: crest %v", QUIETER_DB, crest)

    crest, _ = highest_and_lowest(quiet, 2, .HALF_RECTIFIED)
    testing.expectf(t, abs(crest - 1) < 0.03, "%v dB quieter at a gain of 2: crest %v", QUIETER_DB, crest)
}

@(test)
test_scope_periods_and_gain :: proc(t: ^testing.T) {
    // An in tune sine averaged at 1, 3 and 4 periods across: the line is that many periods of the sine, and at
    // a gain of 2 twice as high as the loudness draws it
    FREQ :: 250.0
    AMP :: 0.25
    GAIN :: 2

    for periods in ([]int{1, 3, 4}) {
        scope := scope_test_init(FREQ)
        defer destroy_scope(&scope)
        set_scope_periods(&scope, periods)
        scope.height_gain = GAIN
        scope.persistence_s = 18 / FREQ
        scope.average_sweeps = true

        samples: [SCOPE_TEST_FRAME]f32
        for _ in 0 ..< 60 {
            scope_test_sine(samples[:], FREQ, scope.sample_clock)
            for &sample in samples {
                sample *= AMP
            }
            audio_capture_write(&scope, samples[:])
            update_scope(&scope)
        }

        points: [dynamic][2]f32
        defer delete(points)
        scope_trace(&scope, &points)

        // In rows, the AC coupling leads by about one, and as much more as the gain draws it higher
        height := AMP / f64(scope.level)
        worst: f64 = 0
        for point in points {
            expected := 0.5 - 0.5 * SCOPE_FILL * height * math.sin(math.TAU * f64(periods) * f64(point.x))
            worst = max(worst, abs(f64(point.y) - expected) * f64(scope.rows))
        }
        testing.expectf(t, worst < 2 * GAIN, "%v periods: %v rows off the sine", periods, worst)

        loudness_height := AMP / f64(loudness_level(AMP))
        testing.expectf(t, abs(height - GAIN * loudness_height) < 0.02, "%v periods: height %v", periods, height)
    }
}

@(test)
test_scope_circle_ends_apart_when_detuned :: proc(t: ^testing.T) {
    // Round the circle the average runs on past its start as the wave went on, not bent into its start: a
    // turn on, an in tune note is where it started, one 31 cents sharp where the next sweep starts, as far on as
    // it slipped in one
    FREQ :: 220.0

    // From the line's first point to the one a turn on, in rows
    end_gap :: proc(off_hz: f64) -> f32 {
        scope := scope_test_init(FREQ)
        defer destroy_scope(&scope)
        set_scope_sweep(&scope, .CIRCLE)
        scope.persistence_s = 18 / FREQ
        scope.average_sweeps = true

        samples: [SCOPE_TEST_FRAME]f32
        for _ in 0 ..< 30 {
            scope_test_sine(samples[:], FREQ + off_hz, scope.sample_clock)
            audio_capture_write(&scope, samples[:])
            update_scope(&scope)
        }

        points: [dynamic][2]f32
        defer delete(points)
        scope_trace(&scope, &points)

        gap := points[scope.average_bins * trace_dots(&scope)] - points[0]
        return math.sqrt(gap.x * gap.x + gap.y * gap.y) * f32(scope.rows)
    }

    in_tune, detuned := end_gap(0), end_gap(4)
    testing.expectf(t, in_tune < 0.1 && detuned > 1, "in tune %v rows apart, detuned %v", in_tune, detuned)
}

@(test)
test_scope_newest_sweep_drawn_whole_from_its_start :: proc(t: ^testing.T) {
    // Without the average the line is the newest whole sweep from its start, like a triggered oscilloscope's,
    // every frame. Over time it runs from one edge to the other without starting over, the sweep's ends off the
    // screen. Round the circle it starts at the top and runs a turn and its overlap. Ended at the newest sample
    // instead, a note 1% sharp stepped wherever that fell. A frame that ends at a different point in a sweep each
    // time, 0.37 of a sweep further on, low (A1, a sweep longer than a frame), in the middle and high (A6).
    for freq in ([]f64{55, 220, 1760}) {
        for sweep in ([]ScopeSweep{.TIME, .CIRCLE}) {
            scope := scope_test_init(freq)
            defer destroy_scope(&scope)
            set_scope_sweep(&scope, sweep)

            frame := SCOPE_TEST_FRAME + int(0.37 / scope.step)
            samples := make([]f32, frame)
            defer delete(samples)
            points: [dynamic][2]f32
            defer delete(points)

            for index in 0 ..< 12 {
                scope_test_sine(samples, freq * 1.01, scope.sample_clock)
                audio_capture_write(&scope, samples)
                update_scope(&scope)
                if index < 6 do continue

                scope_trace(&scope, &points)
                if !testing.expectf(t, len(points) > 1, "%v Hz %v: no line", freq, sweep) do break

                first, last := points[0], points[len(points) - 1]
                if sweep == .TIME {
                    // The sweep runs right to left on the screen, across here from 0 to 1
                    restarts := 0
                    for point_index in 1 ..< len(points) {
                        if points[point_index].x < points[point_index - 1].x {
                            restarts += 1
                        }
                    }
                    testing.expectf(t, restarts == 0, "%v Hz frame %v: started over %v times", freq, index, restarts)
                    testing.expectf(t, first.x < 0.01 && last.x > 0.99, "%v Hz frame %v: from %v to %v across", freq, index, first.x, last.x)
                } else {
                    // At the top: in the middle across, above the middle
                    testing.expectf(t, abs(first.x - 0.5) < 0.01 && first.y < 0.5, "%v Hz frame %v: starts at %v", freq, index, first)
                }
            }
        }
    }
}

@(test)
test_scope_average_starts_over_on_a_whole_sweep :: proc(t: ^testing.T) {
    // A note between C3 and C♯3, the strobe's reference flips from one to the other and the average starts
    // over at the new one. Every frame after, the bins all have a sweep or none yet: one started over
    // partway into a sweep left the bins before it empty, drawn at zero, and stepped where it began.
    NOTE :: 134.6
    freqs := [2]f64{130.81, 138.59}

    scope := scope_test_init(freqs[0])
    defer destroy_scope(&scope)
    scope.persistence_s = 18 / freqs[0]
    scope.average_sweeps = true
    scope.lowpass = true

    samples: [SCOPE_TEST_FRAME]f32
    for frame in 0 ..< 40 {
        // Flips every 7 frames, a frame's samples aren't a whole number of sweeps of either
        if frame % 7 == 6 {
            set_scope_freq(&scope, freqs[(frame / 7 + 1) % 2])
        }

        scope_test_sine(samples[:], NOTE, scope.sample_clock)
        audio_capture_write(&scope, samples[:])
        update_scope(&scope)

        empty := 0
        for weight in scope.average_weights[:scope.average_bins] {
            if weight == 0 {
                empty += 1
            }
        }
        testing.expectf(
            t,
            empty == 0 || empty == scope.average_bins,
            "frame %v: %v of %v bins empty",
            frame,
            empty,
            scope.average_bins,
        )
        if empty > 0 do continue

        // A sine moves by under a twentieth of its peak from one bin to the next
        step, peak: f32
        for bin in 0 ..< scope.average_bins - 1 {
            value := scope.average_sums[bin] / scope.average_weights[bin]
            next := scope.average_sums[bin + 1] / scope.average_weights[bin + 1]
            step = max(step, abs(next - value))
            peak = max(peak, abs(value))
        }
        testing.expectf(t, step < 0.05 * peak, "frame %v: steps %.2f of the peak", frame, step / peak)
    }
}

@(test)
test_scope_circle_ends_smoothly_on_a_string :: proc(t: ^testing.T) {
    // A plucked string a little sharp, its partials sharper the higher (inharmonic), each decaying at its own
    // rate, in a little noise, through the low-pass: every frame, the circle's line bends at its ends and a
    // turn on, where the sweep runs on into its overlap, about as sharply as the wave does round it. A kink,
    // where a bin took other sweeps than its neighbours, would bend it many times as sharply.
    FREQ :: 220.0
    OFF_HZ :: 1.0
    PARTIALS :: 8
    INHARMONICITY :: 1e-4 // a wound string's
    NOISE :: 0.02 // peak, uniform

    scope := scope_test_init(FREQ)
    defer destroy_scope(&scope)
    set_scope_sweep(&scope, .CIRCLE)
    scope.persistence_s = 18 / FREQ
    scope.average_sweeps = true
    scope.lowpass = true

    points: [dynamic][2]f32
    defer delete(points)

    state: u32 = 1
    samples: [SCOPE_TEST_FRAME]f32
    worst: f32 = 0
    for frame in 0 ..< 60 {
        for &sample, i in samples {
            time := f64(scope.sample_clock + i64(i)) / DEFAULT_SAMPLE_RATE
            value: f64 = 0
            for n in 1 ..= PARTIALS {
                partial := f64(n)
                freq := partial * (FREQ + OFF_HZ) * math.sqrt(1 + INHARMONICITY * partial * partial)
                value += math.exp(-time * (0.5 + 0.4 * partial)) / partial * math.sin(math.TAU * freq * time + partial)
            }
            sample = 0.5 * f32(value) + NOISE * test_noise(&state)
        }
        audio_capture_write(&scope, samples[:])
        update_scope(&scope)

        // Once the average has a few sweeps
        if frame < 10 do continue

        // How far each point is out from the middle, in rows, round the line once
        scope_trace(&scope, &points)
        count := len(points)
        radii := make([]f32, count)
        defer delete(radii)
        for &radius, index in radii {
            x, y := points[index].x - 0.5, points[index].y - 0.5
            radius = math.sqrt(x * x + y * y) * f32(scope.rows)
        }

        // A kink bends the radius both ways, sharply, within a couple of bins of an end or of a turn on
        near := 2 * trace_dots(&scope)
        turn := scope.average_bins * trace_dots(&scope)
        at_top, elsewhere: f32
        for index in 1 ..< count - 1 {
            bend := abs(radii[index + 1] - 2 * radii[index] + radii[index - 1])
            if index < near || index >= count - near || abs(index - turn) < near {
                at_top = max(at_top, bend)
            } else {
                elsewhere = max(elsewhere, bend)
            }
        }
        worst = max(worst, at_top / elsewhere)
    }
    testing.expectf(t, worst < 1.5, "bends %.2f times as sharply at the top", worst)
}

@(test)
test_scope_average_has_no_seam :: proc(t: ^testing.T) {
    // A sine in noise through the low-pass, the noise left in the average is smooth too. Taken as they came,
    // the bins behind the newest sample stepped from the ones ahead of it.
    FREQ :: 220.0
    NOISE :: 0.3 // peak, uniform

    scope := scope_test_init(FREQ)
    defer destroy_scope(&scope)
    scope.persistence_s = 18 / FREQ
    scope.average_sweeps = true
    scope.lowpass = true

    state: u32 = 1
    samples: [SCOPE_TEST_FRAME]f32
    for _ in 0 ..< 60 {
        scope_test_sine(samples[:], FREQ, scope.sample_clock)
        for &sample in samples {
            sample = 0.5 * sample + NOISE * test_noise(&state)
        }
        audio_capture_write(&scope, samples[:])
        update_scope(&scope)
    }

    points: [dynamic][2]f32
    defer delete(points)
    scope_trace(&scope, &points)

    // How sharply the line bends from one point to the next, in rows, a step bends it both ways
    sharpest: f32 = 0
    for index in 1 ..< len(points) - 1 {
        bend := points[index + 1].y - 2 * points[index].y + points[index - 1].y
        sharpest = max(sharpest, abs(bend) * f32(scope.rows))
    }
    testing.expectf(t, sharpest < 0.15, "bends %v rows", sharpest)
}

@(test)
test_scope_circle_spins_clockwise_when_sharp :: proc(t: ^testing.T) {
    // 8 periods a frame, four turns, a part of the petals drawn twice would pull them its way
    FREQ :: 480.0
    OFF_HZ :: 1.0

    // From the newest sweep's line
    petals_angle :: proc(scope: ^Scope) -> f64 {
        points: [dynamic][2]f32
        defer delete(points)
        scope_trace(scope, &points)
        return scope_test_petals_angle(scope, points[:])
    }

    sweep_frame :: proc(scope: ^Scope, freq_hz: f64) {
        samples: [SCOPE_TEST_FRAME]f32
        scope_test_sine(samples[:], freq_hz, scope.sample_clock)
        audio_capture_write(scope, samples[:])
        update_scope(scope)
    }

    scope := scope_test_init(FREQ)
    defer destroy_scope(&scope)
    set_scope_sweep(&scope, .CIRCLE)

    // The level starts from nothing, the first frame's first samples are clipped
    for _ in 0 ..< 2 {
        sweep_frame(&scope, FREQ)
    }
    still := petals_angle(&scope)
    for frame in 0 ..< 60 {
        sweep_frame(&scope, FREQ)
        angle := petals_angle(&scope)
        testing.expectf(t, abs(wrap_phase(angle - still)) < 0.02, "frame %v: turned %v", frame, angle - still)
    }

    // Sharp, an eighth of a turn clockwise in a quarter of a second, half the quarter period it slipped.
    // Twice that at twice the angle.
    sweep_frame(&scope, FREQ + OFF_HZ)
    start := petals_angle(&scope)
    for _ in 0 ..< 15 {
        sweep_frame(&scope, FREQ + OFF_HZ)
    }

    turned := wrap_phase(petals_angle(&scope) - start)
    testing.expectf(t, abs(turned + math.PI / 2) < 0.05, "turned %v, expected %v", turned, -math.PI / 2)
}

@(test)
test_scope_pluck_starts_the_average_over :: proc(t: ^testing.T) {
    // A note fading 30 dB a second in a little noise, the average goes on. Plucked again a quarter period on,
    // the first sweep of the pluck starts it over: the line is the new pluck where it is, not mixed with the
    // faded one. The average's gain grows with every sweep while it goes on and starts from 1 again when it
    // starts over, see clear_average. It's only divided back in far past what a second of sweeps reaches.
    FREQ :: 220.0
    AMP :: 0.5
    NOISE :: 0.01 // peak, uniform
    PLUCK_PHASE :: math.PI / 2

    fading :: proc(scope: ^Scope, samples: []f32, state: ^u32) {
        for &sample, index in samples {
            time := f64(scope.sample_clock + i64(index)) / DEFAULT_SAMPLE_RATE
            sample = f32(AMP * math.pow(10, -1.5 * time) * math.sin(math.TAU * FREQ * time)) + NOISE * test_noise(state)
        }
        audio_capture_write(scope, samples)
        update_scope(scope)
    }

    // How far the line is from the pluck, the RMS of its points in samples
    off_pluck :: proc(scope: ^Scope, points: [][2]f32) -> f64 {
        total: f64 = 0
        for point in points {
            value := (0.5 - f64(point.y)) / (0.5 * SCOPE_FILL) * f64(scope.level)
            sine := AMP * math.sin(math.TAU * SCOPE_PERIODS * f64(point.x) + PLUCK_PHASE)
            total += (value - sine) * (value - sine)
        }
        return math.sqrt(total / f64(len(points)))
    }

    scope := scope_test_init(FREQ)
    defer destroy_scope(&scope)
    scope.persistence_s = 18 / FREQ
    scope.average_sweeps = true

    state: u32 = 1
    samples: [SCOPE_TEST_FRAME]f32
    gain := scope.average_gain
    for frame in 0 ..< 60 {
        fading(&scope, samples[:], &state)
        if frame >= 15 {
            testing.expectf(t, scope.average_gain > gain, "frame %v: started over", frame)
        }
        gain = scope.average_gain
    }

    // Faded up to where a sweep starts, and a frame of the pluck from there, a sweep of it and most of the next
    boundary := first_clock_in_sweep(&scope, math.ceil(f64(scope.sample_clock) * scope.step))
    fading(&scope, samples[:boundary - scope.sample_clock], &state)
    for &sample, index in samples {
        time := f64(scope.sample_clock + i64(index)) / DEFAULT_SAMPLE_RATE
        sample = f32(AMP * math.sin(math.TAU * FREQ * time + PLUCK_PHASE)) + NOISE * test_noise(&state)
    }
    audio_capture_write(&scope, samples[:])
    update_scope(&scope)

    points: [dynamic][2]f32
    defer delete(points)
    scope_trace(&scope, &points)
    off := off_pluck(&scope, points[:])
    testing.expectf(t, scope.average_gain < gain && off < 0.03, "gain %v from %v, %v off the pluck", scope.average_gain, gain, off)
}

@(test)
test_scope_backfill_shows_a_low_note_at_once :: proc(t: ^testing.T) {
    // E2 has been playing through the low-pass while the reference was A2. Named, the reference changes to it,
    // and on the frame of the change the averaged line is E2 where it is. From the new samples only, the first
    // whole sweep after the low-pass filled was more than a frame away.
    FREQ :: 82.41

    scope := scope_test_init(110)
    defer destroy_scope(&scope)
    scope.persistence_s = 18 / FREQ
    scope.average_sweeps = true
    scope.lowpass = true

    samples: [SCOPE_TEST_FRAME]f32
    for _ in 0 ..< 30 {
        scope_test_sine(samples[:], FREQ, scope.sample_clock)
        audio_capture_write(&scope, samples[:])
        update_scope(&scope)
    }

    set_scope_freq(&scope, FREQ)
    scope_test_sine(samples[:], FREQ, scope.sample_clock)
    audio_capture_write(&scope, samples[:])
    update_scope(&scope)

    // In rows, from the sine as far ahead as the AC coupling leads it, 1.4° at E2, three rows at the crests. A
    // row more is left over as in test_scope_average_lowpass, without the backfill the line was flat.
    points: [dynamic][2]f32
    defer delete(points)
    scope_trace(&scope, &points)
    lead := math.atan(SCOPE_AC_COUPLING_HZ / FREQ)
    worst: f64 = 0
    for point in points {
        expected := 0.5 - 0.5 * SCOPE_FILL * math.sin(math.TAU * SCOPE_PERIODS * f64(point.x) + lead)
        worst = max(worst, abs(f64(point.y) - expected) * f64(scope.rows))
    }
    testing.expectf(t, worst < 2, "%v rows off the sine", worst)
}

@(test)
test_scope_peak_release :: proc(t: ^testing.T) {
    FREQ :: 220.0

    // A second of a loud note and 0.4 s of it 20 dB quieter: the peak is down at the quieter note's once the
    // loud one left its SCOPE_PEAK_MIN_PERIODS and the peak glided down over a few SCOPE_PEAK_RELEASE_S
    scope := scope_test_beam(FREQ)
    defer destroy_scope(&scope)

    samples: [SCOPE_TEST_FRAME]f32
    for frame in 0 ..< 84 {
        scope_test_sine(samples[:], FREQ, scope.sample_clock)
        if frame >= 60 {
            for &sample in samples {
                sample *= 0.1
            }
        }

        sweep_samples(&scope, samples[:])
    }
    testing.expectf(t, abs(scope.peak - 0.1) < 0.001, "peak %v", scope.peak)
    testing.expectf(t, abs(scope.level - loudness_level(0.1)) < 0.001, "level %v", scope.level)
}

@(test)
test_scope_peak_holds_over_the_screen :: proc(t: ^testing.T) {
    FREQ :: 220.0
    BEAT_PERIODS :: 4 // loud for as many periods, then as many 20% quieter

    // A note whose peak beats, under the persistence of 11 periods. Every copy on the screen is drawn at the
    // same size, the level doesn't follow the quieter periods down.
    scope := scope_test_beam(FREQ)
    defer destroy_scope(&scope)
    scope.persistence_s = 0.05

    samples: [SCOPE_TEST_FRAME]f32
    for frame in 0 ..< 30 {
        scope_test_sine(samples[:], FREQ, scope.sample_clock)
        for &sample, index in samples {
            period := (scope.sample_clock + i64(index)) * i64(FREQ) / DEFAULT_SAMPLE_RATE
            if period / BEAT_PERIODS % 2 == 1 {
                sample *= 0.8
            }
        }
        sweep_samples(&scope, samples[:])
        if frame > 0 {
            testing.expectf(t, scope.level > 0.99, "frame %v: level %v", frame, scope.level)
        }
    }
}
