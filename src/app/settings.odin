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


package app

import "core:fmt"
import "core:math"
import "core:time"

import "../audio"
import "../core"
import "../gfx"

// The settings sheet, opened with the sliders icon on the main screen.
// Everything that isn't needed while tuning lives here, the main screen keeps the note lock.

SEGMENT_WIDTH :: 60

// The rows in gui_settings. The display's options page is at least as tall, see DISPLAY_OPTION_ROWS.
SETTINGS_ROWS :: 7

// The rows of each display's options page, see gui_strobe_display_options and the others after it
DISPLAY_OPTION_ROWS :: [StrobeDisplayType]int{.STROBE = 5, .SCOPE = 6, .TRACE = 2, .LAMP = 5, .SPECTRUM = 4}

// For the longer labels of the display's options
WIDE_SEGMENT_WIDTH :: 80

// The swatches of the Colors row, small discs one in each square of the row's height, the picked one
// ringed in white like on the website, a gap of the sheet's color between the ring and the swatch
SWATCH_DIAMETER :: 16
SWATCH_RING_GAP :: 2
SWATCH_RING_WIDTH :: 1.5

// On the settings and in the View menu
DISPLAY_NAMES :: [StrobeDisplayType]cstring {
    .STROBE   = "Strobe",
    .SCOPE    = "Scope",
    .TRACE    = "Trace",
    .LAMP     = "Lamp",
    .SPECTRUM = "Spectrum",
}

// In the View menu, the settings show the colors themselves, see gui_colorway_row
COLORWAY_NAMES :: [StrobeColorway]cstring {
    .VIBRANT_RED = "Red",
    .MINTY       = "Mint",
    .AMBER       = "Amber",
    .MONO        = "Mono",
    .BY_NOTE     = "By note",
}

// The same on the main screen's display picker, in caps like the other controls' labels
DISPLAY_LABELS :: [StrobeDisplayType]cstring {
    .STROBE   = "STROBE",
    .SCOPE    = "SCOPE",
    .TRACE    = "TRACE",
    .LAMP     = "LAMP",
    .SPECTRUM = "SPECTRUM",
}

// The lamp's persistence and the scope's averaging, the same steps, see PERSISTENCE_STEPS_PERIODS
PERSISTENCE_LABEL: cstring : "Persistence"
AVERAGING_LABEL: cstring : "Averaging"
PERSISTENCE_LABELS :: []cstring{"Off", "Short", "Medium", "Long"}

// The options a tap on a view changes too, in its settings' words on the toast, see show_tap_toast. In the order
// of their values: the rectifiers of core.ScopeShape, the sweeps of core.ScopeSweep, the scales of
// SpectrumScale, and the trace's range in TRACE_RANGE_STEPS_CENTS.
RECTIFIER_LABELS :: []cstring{"Half", "None", "Split"}
SWEEP_LABELS :: []cstring{"Time", "Circle"}
SCALE_LABELS :: []cstring{"SNR", "dBFS"}
RANGE_LABELS :: []cstring{"±25¢", "±50¢"}

// The trace's span, TRACE_SPAN_STEPS_S
SPAN_LABELS :: []cstring{"1 s", "2 s", "5 s"}


// The dropdown whose menu is open, one at a time, on the settings', the input's or the instrument's sheet
Dropdown :: enum {
    NONE,
    DISPLAY,
    INPUT,
    CHANNEL, // the input's
    INSTRUMENT, // the instrument's sheet, what's tuned to, a built-in instrument or a preset
    PRESET_INSTRUMENT,
    TUNING,
    CONCERT_A, // the presets under Concert A's value
}

// Opens or closes the dropdown's menu, the one that's open stays as it is when another closes
gui_settings_dropdown :: proc(
    open: ^Dropdown,
    dropdown: Dropdown,
    rect: gfx.Rect,
    options: []GuiOption,
    selected: ^int,
    left_pad: f32 = 12,
    down := false,
    dividers: []int = nil,
    badges: []Badge = nil,
) {
    is_open := gui_dropdown(
        {rect.x, rect.y},
        rect.width,
        options,
        selected,
        open^ == dropdown,
        left_pad,
        rect.height,
        down,
        dividers,
        badges,
    )
    if is_open {
        open^ = dropdown
    } else if open^ == dropdown {
        open^ = .NONE
    }
}

// Returns close when ✕ is tapped, changes when the strobe or the note detection needs updating. With
// display_options the sheet is the picked display's options, a page of their own behind the › after the
// displays, the ‹ back to the settings. confirm_reset is whether RESET was tapped once and asks.
gui_settings :: proc(
    sheet_layout: SheetLayout,
    config: ^Config,
    display_options: ^bool,
    confirm_reset: ^bool,
    open: ^Dropdown,
) -> (
    close: bool,
    changes: ConfigChanges,
    unlock: bool, // its button in the header was tapped, built with UNLOCK only
) {
    // The controls end short of the ✕, the › after the displays sits in the column under it. The display's
    // options line up with them.
    sheet_layout := sheet_layout
    sheet_layout.end_inset = ICON_SHEET_SIZE + SETTINGS_CHEVRON_GAP

    if display_options^ {
        close, changes = gui_display_options_page(sheet_layout, config, display_options)
        return
    }

    close = draw_sheet_header(sheet_layout, "Settings", settings_details())
    when UNLOCK != "" do unlock = gui_settings_unlock(sheet_layout)

    // How it looks first, its menu has the rows under it to open over, then what's measured
    row := 0
    display_rect := gui_display_row(sheet_layout, &row, display_options)

    // The displays read the colors and the glow from the config as they draw, nothing to retune
    gui_colorway_row(sheet_layout, &row, config)

    // Lights the stripes like a lamp behind the disc, in the hue of the colors above, and the scope's beam glows.
    // The plots stay sharp.
    gui_settings_segmented(sheet_layout, &row, "Retro glow", {"Off", "On"}, &config.strobe_glow)

    concert_a_changed, concert_a_value := gui_concert_a_row(sheet_layout, &row, config)
    if concert_a_changed {
        changes += {.RETUNE}
    }

    // What the readout, the gauge and the trace read: the fundamental's track, the 2nd partial's, or a blend, the
    // whole wave like most tuners. A guitar or piano string's partials run a little sharp, each reads its own cents.
    if gui_settings_segmented(sheet_layout, &row, "Readout", {"1×", "2×", "Blend"}, &config.readout_source) {
        changes += {.READOUT}
    }

    // How long every cents number averages, the same fit on every display: the readout, the tracks' cents, the
    // trace, and the whole wave's average as much longer. The longer evens out a voice's vibrato into its mean
    // pitch, a string being tuned shows later on the numbers while the stripes move at once.
    // In milliseconds, a 0.15 looks longer than a 0.4 at a glance
    if gui_steps(sheet_layout, &row, "Readout speed", {"150 ms", "400 ms"}, &config.readout_fit_s, READOUT_FIT_STEPS_S) {
        changes += {.READOUT}
    }

    if gui_reset_row(sheet_layout, &row, config, confirm_reset) {
        changes += {.RETUNE}
    }

    // Last, their menus open down over the rows under them
    gui_display_dropdown(open, display_rect, config)
    if gui_concert_a_menu(open, concert_a_value, config) {
        changes += {.RETUNE}
    }
    return
}

SETTINGS_CHEVRON_GAP :: 8 // between a row's control and the › after it

// The picked display's options, a page of their own. The ‹ goes back to the settings.
gui_display_options_page :: proc(
    sheet_layout: SheetLayout,
    config: ^Config,
    display_options: ^bool,
) -> (
    close: bool,
    changes: ConfigChanges,
) {
    display_names := DISPLAY_NAMES
    back: bool
    close, back = draw_back_header(sheet_layout, display_names[config.strobe_display_type])
    if back {
        display_options^ = false
    }

    switch config.strobe_display_type {
    case .STROBE:
        changes = gui_strobe_display_options(sheet_layout, config)
    case .SCOPE:
        gui_scope_display_options(sheet_layout, config)
    case .TRACE:
        gui_trace_display_options(sheet_layout, config)
    case .LAMP:
        gui_lamp_display_options(sheet_layout, config)
    case .SPECTRUM:
        gui_spectrum_display_options(sheet_layout, config)
    }
    return
}

// The header of the display's options, the ‹ before the title back to the settings. Returns close when
// the ✕ is tapped and back when the ‹ is.
draw_back_header :: proc(sheet_layout: SheetLayout, title: cstring) -> (close: bool, back: bool) {
    GAP :: 6
    shifted := sheet_layout
    shifted.title.x += ICON_SHEET_SIZE + GAP
    close = draw_sheet_header(shifted, title)
    position := sheet_layout.title
    draw_centered_icon(ICON_CARET_LEFT, {position.x, position.y, ICON_SHEET_SIZE, TITLE_SIZE}, icon_color, .SHEET)

    // From the sheet's edge past the title, as tall as the ✕'s
    right := shifted.title.x + measure_label(pixel_fonts.title, title, 1).x + GAP
    back = gui_button({sheet_layout.sheet.x, sheet_layout.close.y, right - sheet_layout.sheet.x, sheet_layout.close.height})
    return
}

// Concert A, a step at a time over its range. Its value has a caret after it and opens the presets' menu, see
// gui_concert_a_menu. Returns whether a step changed it and where the value is, the menu's button.
gui_concert_a_row :: proc(sheet_layout: SheetLayout, row: ^int, config: ^Config) -> (changed: bool, value: gfx.Rect) {
    widest: f32
    for hz in PITCH_STANDARD_MIN ..= PITCH_STANDARD_MAX {
        widest = max(widest, measure_label(pixel_fonts.label, fmt.ctprintf("%d Hz", hz), 1).x)
    }
    rect := settings_row(sheet_layout, row^, "Concert A", stepper_width(widest + DROPDOWN_LABEL_GAP + ICON_SIZE))
    row^ += 1

    value = {rect.x + STEPPER_BUTTON_WIDTH, rect.y, rect.width - 2 * STEPPER_BUTTON_WIDTH, rect.height}
    steps, _ := gui_stepper_buttons(rect, fmt.ctprintf("%.0f Hz", config.pitch_standard), menu = true)
    if steps == 0 do return

    config.pitch_standard = clamp(config.pitch_standard + steps, PITCH_STANDARD_MIN, PITCH_STANDARD_MAX)
    return true, value
}

// The Concert A presets, a menu under its value. Drawn last, it opens down over the rows under it. Returns
// whether one was picked.
gui_concert_a_menu :: proc(open: ^Dropdown, value: gfx.Rect, config: ^Config) -> bool {
    presets := CONCERT_A_PRESETS_HZ
    options: [len(presets)]GuiOption
    for preset, index in presets {
        options[index] = {i32(index), fmt.tprintf("%.0f Hz", preset)}
    }

    is_open, picked := gui_dropdown_menu(value, options[:], open^ == .CONCERT_A, down = true)
    if is_open {
        open^ = .CONCERT_A
    } else if open^ == .CONCERT_A {
        open^ = .NONE
    }

    index, ok := picked.?
    if !ok do return false

    config.pitch_standard = presets[index]
    return true
}

// The row of the display dropdown, drawn last by gui_display_dropdown, and the › after it under the ✕ that
// opens the picked display's options. Returns where the dropdown goes.
gui_display_row :: proc(sheet_layout: SheetLayout, row: ^int, display_options: ^bool) -> gfx.Rect {
    options := display_menu_options()
    rect := settings_row(sheet_layout, row^, "Display", dropdown_width(options[:]))
    row^ += 1

    right := rect.x + rect.width
    draw_centered_icon(ICON_CARET_RIGHT, {right + SETTINGS_CHEVRON_GAP, rect.y, ICON_SHEET_SIZE, rect.height}, icon_color, .SHEET)

    // From the control to the sheet's edge, the row's height
    sheet_right := sheet_layout.sheet.x + sheet_layout.sheet.width
    if gui_button(touch_area({right, rect.y, sheet_right - right, rect.height})) {
        display_options^ = true
    }

    return rect
}

// The colors as swatches like the website's picker under its strobe: a disc per colorway, its lit stripes
// on the left and the dark ones on the right, the picked one ringed. Each tap area is a square of the row's
// height around its swatch, the first swatch starts and the last ends where a pill would.
gui_colorway_row :: proc(sheet_layout: SheetLayout, row: ^int, config: ^Config) {
    colorways := COLORWAYS
    pitch := sheet_layout.row_height
    rect := settings_row(sheet_layout, row^, "Colors", f32(len(colorways) - 1) * pitch + SWATCH_DIAMETER)
    row^ += 1

    for colors, colorway in colorways {
        center_x := rect.x + f32(int(colorway)) * pitch + SWATCH_DIAMETER / 2
        top := rect.y + (rect.height - SWATCH_DIAMETER) / 2
        swatch := gfx.Rect{center_x - SWATCH_DIAMETER / 2, top, SWATCH_DIAMETER, SWATCH_DIAMETER}
        if colorway == config.strobe_colorway {
            draw_swatch_ring(swatch)
        } else if gui_button(touch_area({center_x - pitch / 2, rect.y, pitch, rect.height})) {
            config.strobe_colorway = colorway
        }

        if colorway == .BY_NOTE {
            draw_note_wheel(swatch)
        } else {
            gfx.draw_split_disc(swatch, gfx.hex(colors.x), gfx.hex(colors.y))
        }
    }
}

// The By note swatch, the notes' lit colors in slices round a disc, C at the top
draw_note_wheel :: proc(swatch: gfx.Rect) {
    colors: [12]gfx.Color
    for pair, note in NOTE_COLORS {
        colors[note] = gfx.hex(pair.x)
    }
    gfx.draw_sector_disc({swatch.x + swatch.width / 2, swatch.y + swatch.height / 2}, swatch.width / 2, colors[:], 0.75)
}

// The white ring around the picked swatch, the sheet's color in the gap between them so the ring doesn't
// run into the mono swatch's white half
draw_swatch_ring :: proc(swatch: gfx.Rect) {
    around :: proc(rect: gfx.Rect, by: f32) -> gfx.Rect {
        return {rect.x - by, rect.y - by, rect.width + 2 * by, rect.height + 2 * by}
    }

    gfx.draw_pill(around(swatch, SWATCH_RING_GAP + SWATCH_RING_WIDTH), text_color_white)
    gfx.draw_pill(around(swatch, SWATCH_RING_GAP), gfx.hex(sheet_bg_color))
}

// Everything back to the defaults, the presets stay. The first tap asks, the second resets, a tap anywhere
// else leaves the settings as they are. Returns true when it reset.
gui_reset_row :: proc(sheet_layout: SheetLayout, row: ^int, config: ^Config, confirm_reset: ^bool) -> (reset: bool) {
    rect := settings_row(sheet_layout, row^, "Reset to defaults", 0)
    row^ += 1

    if gui_small_button(rect.x, rect, "SURE?" if confirm_reset^ else "RESET", warn = confirm_reset^) {
        if confirm_reset^ {
            reset_config(config)
            reset = true
        }
        confirm_reset^ = !confirm_reset^
    } else if gfx.mouse_pressed() {
        confirm_reset^ = false
    }
    return
}

gui_display_dropdown :: proc(open: ^Dropdown, rect: gfx.Rect, config: ^Config) {
    options := display_menu_options()
    selected := int(config.strobe_display_type)
    gui_settings_dropdown(open, .DISPLAY, rect, options[:], &selected, down = true)
    config.strobe_display_type = StrobeDisplayType(selected)
}

// The displays as the dropdown's options, in the order of StrobeDisplayType
display_menu_options :: proc() -> (options: [len(StrobeDisplayType)]GuiOption) {
    display_names := DISPLAY_NAMES
    for name, type in display_names {
        options[int(type)] = {i32(type), string(name)}
    }
    return
}

// The strobe's options, a row each. Returns changes when the strobe needs updating.
gui_strobe_display_options :: proc(sheet_layout: SheetLayout, config: ^Config) -> (changes: ConfigChanges) {
    row := 0
    gui_settings_segmented(sheet_layout, &row, "Shape", {"Flat", "Wheel", "Curved"}, &config.strobe_shape, WIDE_SEGMENT_WIDTH)

    // Harmonic shows a track per partial, vernier the same frequency at different sensitivities
    if gui_settings_segmented(sheet_layout, &row, "Mode", {"Harmonic", "Vernier"}, &config.strobe_mode, WIDE_SEGMENT_WIDTH) {
        changes += {.RETUNE}
    }

    // 200% and 400% spin two and four times as fast per cent, for the final adjustment
    spin_labels := []cstring{"100%", "200%", "400%"}
    if gui_steps(sheet_layout, &row, "Spin rate", spin_labels, &config.strobe_spin_rate, STROBE_SPIN_RATE_STEPS) {
        changes += {.SPEED}
    }

    // The labels on the tracks: the partial, and how far off it is
    harmonic := config.strobe_mode == .HARMONIC
    gui_settings_segmented(sheet_layout, &row, "Partials", {"Off", "1×", "Hz", "Note"}, &config.partial_labels, enabled = harmonic)
    gui_settings_segmented(sheet_layout, &row, "Track cents", {"Off", "On"}, &config.show_band_cents, enabled = harmonic)
    return
}

gui_scope_display_options :: proc(sheet_layout: SheetLayout, config: ^Config) {
    row := 0

    // Tapping the scope flips it too
    gui_settings_segmented(sheet_layout, &row, "Sweep", SWEEP_LABELS, &config.scope_sweep)

    // How many periods across or round the circle, fewer show the wave's shape wider
    labels := PERIODS_LABELS
    periods_index := config.scope_periods - 1
    if gui_settings_segmented(sheet_layout, &row, "Periods", labels[:], &periods_index) {
        config.scope_periods = periods_index + 1
    }

    gui_gain_row(sheet_layout, &row, &config.scope_gain)
    gui_settings_segmented(sheet_layout, &row, "Low-pass", {"Off", "On"}, &config.scope_lowpass)

    // How many sweeps the beam is drawn through, the noise cancels out over more and a detuned note smears
    gui_persistence_row(sheet_layout, &row, AVERAGING_LABEL, &config.scope_averaging_periods)

    // The averaged sweeps as a solid line or an analog scope's phosphor, bright where the beam lingers
    gui_settings_segmented(sheet_layout, &row, "Beam", {"Solid", "Phosphor"}, &config.scope_beam, WIDE_SEGMENT_WIDTH)
}

// The scope's periods, 1 to core.SCOPE_MAX_PERIODS
PERIODS_LABELS :: [core.SCOPE_MAX_PERIODS]cstring{"1", "2", "3", "4"}

// The scope's or the lamp's Gain, a quarter at a time, as a percentage like a player's volume over 100%. A
// double click puts it back to 100%.
gui_gain_row :: proc(sheet_layout: SheetLayout, row: ^int, gain: ^f32) {
    widest: f32
    for step := f32(SCOPE_GAIN_MIN); step <= SCOPE_GAIN_MAX; step += SCOPE_GAIN_STEP {
        widest = max(widest, measure_label(pixel_fonts.label, gain_text(step), 1).x)
    }
    rect := settings_row(sheet_layout, row^, "Gain", stepper_width(widest))
    row^ += 1

    steps, reset := gui_stepper_buttons(rect, gain_text(gain^))
    if reset {
        gain^ = SCOPE_GAIN_MIN
    }

    gain^ = clamp(gain^ + steps * SCOPE_GAIN_STEP, SCOPE_GAIN_MIN, SCOPE_GAIN_MAX)

    gain_text :: proc(gain: f32) -> cstring {
        return fmt.ctprintf("%.0f%%", 100 * gain)
    }
}

gui_trace_display_options :: proc(sheet_layout: SheetLayout, config: ^Config) {
    row := 0
    gui_steps(sheet_layout, &row, "Span", SPAN_LABELS, &config.trace_seconds, TRACE_SPAN_STEPS_S)
    gui_steps(sheet_layout, &row, "Range", RANGE_LABELS, &config.trace_range_cents, TRACE_RANGE_STEPS_CENTS)
}

gui_lamp_display_options :: proc(sheet_layout: SheetLayout, config: ^Config) {
    row := 0

    // The positive half of the wave like a mechanical strobe's lamp, the wave as it is, or both halves split.
    // Tapping the lamp goes round them too.
    gui_settings_segmented(sheet_layout, &row, "Rectifier", RECTIFIER_LABELS, &config.lamp_shape)

    // Over 100% the crests are cut off at the top of the screen and their stripes lit wider
    gui_gain_row(sheet_layout, &row, &config.lamp_gain)
    gui_persistence_row(sheet_layout, &row, PERSISTENCE_LABEL, &config.screen_persistence_periods)
    gui_settings_segmented(sheet_layout, &row, "Low-pass", {"Off", "On"}, &config.lamp_lowpass)

    // A line across the middle, marks where each period starts and halfway through it, notches at the quarters
    gui_settings_segmented(sheet_layout, &row, "Grid", {"Off", "On"}, &config.lamp_grid)
}

gui_spectrum_display_options :: proc(sheet_layout: SheetLayout, config: ^Config) {
    row := 0
    gui_steps(sheet_layout, &row, "Window", {"85 ms", "170 ms", "340 ms"}, &config.spectrum_windows, SPECTRUM_WINDOW_STEPS)
    gui_settings_segmented(sheet_layout, &row, "Scale", SCALE_LABELS, &config.spectrum_scale)
    gui_settings_segmented(sheet_layout, &row, "Labels", {"Off", "Note", "Hz", "Both"}, &config.spectrum_labels)
    gui_settings_segmented(sheet_layout, &row, "Peak level", {"Off", "On"}, &config.spectrum_peak_level)
}

// The lamp's persistence or the scope's averaging, in PERSISTENCE_STEPS_PERIODS. A long label leaves less room
// on a narrow phone, the segments shrink to fit beside it.
gui_persistence_row :: proc(sheet_layout: SheetLayout, row: ^int, label: cstring, periods: ^f32) {
    LABEL_GAP :: 12
    labels := PERSISTENCE_LABELS
    room := sheet_layout.width - sheet_layout.end_inset - measure_label(pixel_fonts.label, label, 1).x - LABEL_GAP
    segment_width := min(SEGMENT_WIDTH, room / f32(len(labels)))
    gui_steps(sheet_layout, row, label, labels, periods, PERSISTENCE_STEPS_PERIODS, segment_width)
}

// A settings row of a value that's one of a few steps, a label each. None is picked for a value set in the
// config file between them. Returns whether a tap changed value.
gui_steps :: proc(
    sheet_layout: SheetLayout,
    row: ^int,
    label: cstring,
    labels: []cstring,
    value: ^f32,
    steps: [$N]f32,
    segment_width: f32 = WIDE_SEGMENT_WIDTH,
) -> bool {
    step := -1
    for step_value, index in steps {
        if value^ == step_value {
            step = index
        }
    }
    if !gui_settings_segmented(sheet_layout, row, label, labels, &step, segment_width) do return false

    value^ = steps[step]
    return true
}


// A track's own sheet, opened by tapping it on the strobe in harmonic mode. Shorter than the settings so the
// strobe stays in sight while the track is tuned. Returns close when ✕ is tapped, changes when the strobe
// needs updating.
TRACK_SETTINGS_ROWS :: 5 // the last is room for the buttons that add and remove tracks

gui_track_settings :: proc(
    sheet_layout: SheetLayout,
    config: ^Config,
    track: int,
    band: core.PhaseBand,
) -> (
    close: bool,
    changes: ConfigChanges,
) {
    close = draw_track_header(sheet_layout, track, band)

    slot, ok := track_slot(config, track).?
    if !ok do return

    reset_partial := track_reset_partial(config, slot)
    row := 0
    if gui_partial_row(sheet_layout, &row, config, slot, reset_partial) {
        changes += {.RETUNE}
    }
    if gui_target_offset_row(sheet_layout, &row, config, slot) {
        changes += {.RETUNE}
    }

    // On top of the strobe's spin rate, a high partial spins faster than the rest. In percent, × is for partials.
    speed_labels := []cstring{"25%", "50%", "100%", "200%"}
    if gui_steps(sheet_layout, &row, "Spin rate", speed_labels, &config.strobe_speeds[slot], TRACK_SPEED_STEPS, SEGMENT_WIDTH) {
        changes += {.SPEED}
    }

    if gui_reset_track_row(sheet_layout, &row, config, slot, reset_partial) {
        changes += {.RETUNE}
    }
    if gui_add_remove_track(sheet_layout, config, slot) {
        changes += {.RETUNE}
    }

    return
}

// The title, then the note the track follows and its target
draw_track_header :: proc(sheet_layout: SheetLayout, track: int, band: core.PhaseBand) -> (close: bool) {
    title := fmt.ctprintf("Track %d", track + 1)
    in_range := "" if band.in_range else " · too high to show"
    details := fmt.ctprintf("%s · %.1f Hz%s", core.note_name(band.note), band.freq_hz, in_range)
    return draw_sheet_header(sheet_layout, title, details)
}

// What the track goes back to, its default partial. A track added on top of the defaults keeps its own.
track_reset_partial :: proc(config: ^Config, slot: int) -> f32 {
    defaults := config_defaults
    partial := defaults.strobe_intervals[slot]
    return partial if partial >= 1 else config.strobe_intervals[slot]
}

// A step at a time along TRACK_PARTIALS, a scroll can take a few. Reset goes back to reset_partial.
gui_partial_row :: proc(sheet_layout: SheetLayout, row: ^int, config: ^Config, slot: int, reset_partial: f32) -> bool {
    widest: f32
    for listed in TRACK_PARTIALS {
        widest = max(widest, measure_label(pixel_fonts.label, partial_text(listed), 1).x)
    }

    widest += measure_label(pixel_fonts.label_times, "×").x
    rect := settings_row(sheet_layout, row^, "Partial", stepper_width(widest))
    row^ += 1

    partial := config.strobe_intervals[slot]
    steps, reset := gui_stepper_buttons(rect, partial_text(partial), times = true)
    if reset {
        partial = reset_partial
    } else {
        for _ in 0 ..< abs(int(steps)) {
            partial = next_partial_above(partial) if steps > 0 else next_partial_below(partial)
        }
    }
    if partial == config.strobe_intervals[slot] do return false

    config.strobe_intervals[slot] = partial
    return true
}

// The track stands still this far off the exact partial, eg a stretched octave. No sign on the exact partial.
gui_target_offset_row :: proc(sheet_layout: SheetLayout, row: ^int, config: ^Config, slot: int) -> bool {
    STEPS :: int(TRACK_OFFSET_MAX_CENTS / TRACK_OFFSET_STEP_CENTS)

    widest: f32
    for step in -STEPS ..= STEPS {
        text := offset_cents_text(f32(step) * TRACK_OFFSET_STEP_CENTS)
        widest = max(widest, measure_label(pixel_fonts.label, text, 1).x)
    }
    rect := settings_row(sheet_layout, row^, "Target offset", stepper_width(widest))
    row^ += 1

    offset := config.strobe_offsets_cents[slot]
    steps, reset := gui_stepper_buttons(rect, offset_cents_text(offset))
    if reset {
        offset = 0
    }

    offset = clamp(offset + steps * TRACK_OFFSET_STEP_CENTS, -TRACK_OFFSET_MAX_CENTS, TRACK_OFFSET_MAX_CENTS)
    if offset == config.strobe_offsets_cents[slot] do return false

    config.strobe_offsets_cents[slot] = offset
    return true
}

gui_reset_track_row :: proc(sheet_layout: SheetLayout, row: ^int, config: ^Config, slot: int, reset_partial: f32) -> bool {
    rect := settings_row(sheet_layout, row^, "Reset track", 0)
    row^ += 1
    if !gui_small_button(rect.x, rect, "RESET") do return false

    clear_track(config, slot, reset_partial)
    return true
}

// On the partial with no target offset, at the strobe's spin rate. On 0 it's removed, cleared so a track
// added there later starts fresh.
clear_track :: proc(config: ^Config, slot: int, partial: f32) {
    config.strobe_intervals[slot] = partial
    config.strobe_offsets_cents[slot] = 0
    config.strobe_speeds[slot] = 1
}

TRACK_BUTTONS_HEIGHT :: 28
TRACK_BUTTONS_GAP :: 8

// Not a row: centred at the bottom of the sheet with no label or line and smaller than the controls, these
// change the strobe and not the track above. Remove takes this track out, Add puts one on top, following the
// next whole partial above the one under it, the 1½ fifth is only for picking by hand. Not above the highest
// partial, a track added there would be the top one again.
gui_add_remove_track :: proc(sheet_layout: SheetLayout, config: ^Config, slot: int) -> bool {
    count, top := track_count_and_top(config)
    partials := TRACK_PARTIALS
    highest := partials[len(partials) - 1]

    remove_width := icon_button_width("Remove")
    width := remove_width + TRACK_BUTTONS_GAP + icon_button_width("Add")
    position := [2]f32{sheet_layout.rows.x + math.round((sheet_layout.width - width) / 2), sheet_layout.bottom - TRACK_BUTTONS_HEIGHT}
    remove := gui_icon_button(position, TRACK_BUTTONS_HEIGHT, ICON_MINUS, "Remove", count > 1)

    position.x += remove_width + TRACK_BUTTONS_GAP
    can_add := top + 1 < core.MAX_BANDS && config.strobe_intervals[top] < highest
    add := gui_icon_button(position, TRACK_BUTTONS_HEIGHT, ICON_PLUS, "Add", can_add)

    if add {
        config.strobe_intervals[top + 1] = min(math.floor(config.strobe_intervals[top]) + 1, highest)
        return true
    }
    if remove {
        remove_track(config, slot)
        return true
    }
    return false
}

// The tracks above move down a slot, so there's no gap for Add to step over, and the top slot is cleared
remove_track :: proc(config: ^Config, slot: int) {
    for above in slot + 1 ..< core.MAX_BANDS {
        config.strobe_intervals[above - 1] = config.strobe_intervals[above]
        config.strobe_offsets_cents[above - 1] = config.strobe_offsets_cents[above]
        config.strobe_speeds[above - 1] = config.strobe_speeds[above]
    }
    clear_track(config, core.MAX_BANDS - 1, 0)
}

// How many tracks there are and the slot of the top one
track_count_and_top :: proc(config: ^Config) -> (count, top: int) {
    for interval, slot in config.strobe_intervals {
        if interval < 1 do continue

        count += 1
        top = slot
    }
    return
}


// The input's sheet, opened by tapping its level on the main screen. A phone routes the input itself, built-in
// mic, headset or an audio interface, it has no picker and no channels.
INPUT_ROWS :: 4 when gfx.MOBILE else 6

// The input's channels listed, an interface's usual 8 or 16 inputs. Further down the menu would run off the
// window, those channels are averaged.
MAX_LISTED_CHANNELS :: 16

// The input's levels on its sheet, held a moment to be read, see INPUT_STATS_HOLD_S
InputStats :: struct {
    level_dbfs:      f32,
    background_dbfs: f32, // the pitch detection's noise floor, the room with no note
    snr_db:          f32, // the level over it
}

// How long the levels on the input's sheet stay before the next ones, they change every frame
INPUT_STATS_HOLD_S :: 0.25

// The picker and the channel measured, the rate the input runs at and what's measured of it, and how far its
// level is over the background. The capture's device rate is the device's own, its sample rate what's measured
// after a fast one's decimation. Returns close when ✕ is tapped.
gui_audio_input :: proc(sheet_layout: SheetLayout, input: ^AudioInput, channel: ^int, open: ^Dropdown) -> (close: bool) {
    capture := input.capture
    device_rate, sample_rate, stats := capture.device_rate, capture.sample_rate, input.stats

    device_name := "No input"
    if audio.device_count(capture) > 0 {
        device_name = audio.device_name(capture, capture.active_device)
    }

    close = draw_sheet_header(sheet_layout, "Input", fmt.ctprintf("%s", device_name))
    row := 0

    // The picker's and the channel's rows, their menus open down over the rows under them and are drawn after
    // them. Device's over Channel's.
    picker: gfx.Rect
    channels: [dynamic]GuiOption
    channel_rect: gfx.Rect
    when gfx.MOBILE do _, _, _ = picker, channels, channel_rect // a phone has the one microphone

    when !gfx.MOBILE {
        picker = settings_row(sheet_layout, row, "Device", 240)
        row += 1

        channels = channel_options(capture)
        channel_rect = settings_row(sheet_layout, row, "Channel", dropdown_width(channels[:]))
        row += 1
    }

    // Never resampled. A fast one is halved to what's measured, a slow one can't hold the high partials.
    {
        text := khz(sample_rate)
        color := text_color_white
        if sample_rate == 0 {
            text = "-"
        } else if device_rate != sample_rate {
            text = fmt.ctprintf("%s, measured at %s", khz(device_rate), khz(sample_rate))
        } else if sample_rate < core.LOW_SAMPLE_RATE {
            text = fmt.ctprintf("%s, nothing over %s", khz(sample_rate), khz(core.MAX_BAND_NORM_FREQ * sample_rate))
            color = warning_color
        }
        value_row(sheet_layout, &row, "Sample rate", text, color)
    }

    value_row(sheet_layout, &row, "Level", decibels(stats.level_dbfs, "dBFS"))
    value_row(sheet_layout, &row, "Noise floor", decibels(stats.background_dbfs, "dBFS"))
    value_row(sheet_layout, &row, "SNR", decibels(stats.snr_db, "dB"))

    when !gfx.MOBILE {
        // One the device doesn't have is averaged and shows as Mix, the pick stays for the device it was made on
        // until another one is picked
        shown := channel^ if channel^ < len(channels) else audio.MIX_CHANNELS
        picked := shown
        gui_settings_dropdown(open, .CHANNEL, channel_rect, channels[:], &picked, down = true)
        if picked != shown {
            channel^ = picked
        }

        if len(input.devices) > 0 {
            gui_settings_dropdown(open, .INPUT, picker, input.devices[:], &input.device_index, left_pad = 36, down = true)
            draw_centered_icon(ICON_MICROPHONE, {picker.x + 12, picker.y, ICON_SIZE, picker.height}, icon_color)
        }
    }
    return

    // Mix, then the device's channels by number, each option's index its channel. Always a menu, a single
    // channel's too: a row that turns into a value and back with the device was harder to find.
    channel_options :: proc(capture: ^audio.Capture) -> [dynamic]GuiOption {
        options := make([dynamic]GuiOption, context.temp_allocator)
        count := min(audio.channel_count(capture), MAX_LISTED_CHANNELS)
        append(&options, GuiOption{audio.MIX_CHANNELS, "Mix"})
        for number in 1 ..= count {
            append(&options, GuiOption{i32(number), fmt.tprintf("%d", number)})
        }
        return options
    }

    // A row of a value to read, right aligned like the controls
    value_row :: proc(sheet_layout: SheetLayout, row: ^int, label, text: cstring, color := text_color_white) {
        rect := settings_row(sheet_layout, row^, label, 0)
        row^ += 1
        font := pixel_fonts.label
        draw_text_right(font.font, text, {rect.x + rect.width, rect.y + (rect.height - LABEL_SIZE) / 2}, font.size, 1, color)
    }

    // 48 kHz, 44.1 kHz
    khz :: proc(hz: f32) -> cstring {
        if math.mod(hz, 1000) == 0 do return fmt.ctprintf("%.0f kHz", hz / 1000)

        return fmt.ctprintf("%.1f kHz", hz / 1000)
    }

    // A level, none before there is one or for silence
    decibels :: proc(value: f32, unit: string) -> cstring {
        if math.is_nan(value) || math.is_inf(value) do return "-"

        return fmt.ctprintf("%.1f %s", value, unit)
    }
}

// Where the track's partial, offset and speed are in the config, the tracks are the partials above 0
track_slot :: proc(config: ^Config, track: int) -> Maybe(int) {
    count := 0
    for interval, slot in config.strobe_intervals {
        if interval < 1 do continue
        if count == track do return slot

        count += 1
    }
    return nil
}

// The first of TRACK_PARTIALS above the partial, which can be one set in the config file between them. The
// highest stays.
next_partial_above :: proc(partial: f32) -> f32 {
    for listed in TRACK_PARTIALS {
        if listed > partial do return listed
    }
    return partial
}

// The first of TRACK_PARTIALS below the partial, see next_partial_above. The lowest stays.
next_partial_below :: proc(partial: f32) -> f32 {
    partials := TRACK_PARTIALS
    #reverse for listed in partials {
        if listed < partial do return listed
    }
    return partial
}


// 24pt icon in the middle of a 2x larger touch area
gui_settings_button :: proc(position: [2]f32) -> bool {
    draw_icon(ICON_SLIDERS, position, icon_color, .LARGE)
    return gui_button({position.x - 12, position.y - 12, 48, 48})
}


// A settings row of one of a few options, the labels in the order of value's enum, or off and on for a
// bool. Returns whether a tap changed value. Dimmed and dead when not enabled.
gui_settings_segmented :: proc(
    sheet_layout: SheetLayout,
    row: ^int,
    label: cstring,
    labels: []cstring,
    value: ^$T,
    segment_width: f32 = SEGMENT_WIDTH,
    enabled := true,
) -> bool {
    rect := settings_row(sheet_layout, row^, label, f32(len(labels)) * segment_width, enabled)
    row^ += 1
    selected, ok := gui_segmented(rect, labels, int(value^), enabled)
    if !ok do return false

    when T == bool {
        value^ = selected == 1
    } else {
        value^ = T(selected)
    }
    return true
}

// Label on the left, the control right aligned short of the sheet's end_inset, returns where the control
// goes. The label is dimmed when the control isn't enabled.
settings_row :: proc(sheet_layout: SheetLayout, index: int, label: cstring, control_width: f32, enabled := true) -> gfx.Rect {
    left, width, row_height := sheet_layout.rows.x, sheet_layout.width, sheet_layout.row_height
    y := sheet_layout.rows.y + f32(index) * row_height

    color := text_color_light if enabled else text_color_disabled
    draw_label(pixel_fonts.label, label, {left, y + (row_height - LABEL_SIZE) / 2}, color, 1)
    gfx.draw_rect({left, y + row_height - 1}, {width, 1}, settings_separator_color)

    return {
        left + width - sheet_layout.end_inset - control_width,
        y + SHEET_CONTROL_MARGIN,
        control_width,
        row_height - 2 * SHEET_CONTROL_MARGIN,
    }
}

// The pills are slimmer than a finger, taps anywhere in the height of their row count
touch_area :: proc(rect: gfx.Rect) -> gfx.Rect {
    return {rect.x, rect.y - SHEET_CONTROL_MARGIN, rect.width, rect.height + 2 * SHEET_CONTROL_MARGIN}
}


// For what can't be undone, a reset or a clear: smaller than the controls and in capitals, it isn't tapped
// in passing. right is its right edge, control is where settings_row puts the row's control, the button is
// in its middle and the touch area as tall as the row. Dimmed and dead when not enabled. warn is the
// question it asks first, SURE? in amber.
gui_small_button :: proc(right: f32, control: gfx.Rect, label: cstring, enabled := true, warn := false) -> bool {
    HEIGHT :: 26

    font := pixel_fonts.label_small
    width := small_button_width(label)
    middle := control.y + control.height / 2
    rect := gfx.Rect{right - width, middle - HEIGHT / 2, width, HEIGHT}
    touch := touch_area({rect.x, control.y, width, control.height})

    fill := pill_gray if enabled && gui_button_held(touch) else pill_dark
    label_color := text_color_white if enabled else text_color_disabled
    if warn {
        fill, label_color = pill_yellow, text_color_dark
    }

    gfx.draw_pill(rect, fill)
    draw_label(font, label, {rect.x + SMALL_BUTTON_PADDING, middle - LABEL_SMALL_SIZE / 2}, label_color, 1)

    return enabled && gui_button(touch)
}

SMALL_BUTTON_PADDING :: 12 // left and right of the label

// Buttons side by side are lined up by it
small_button_width :: proc(label: cstring) -> f32 {
    return math.round(measure_label(pixel_fonts.label_small, label, 1).x) + 2 * SMALL_BUTTON_PADDING
}


// A narrow pill as wide as its icon and label, pos is its top left. Dimmed and dead when not enabled.
gui_icon_button :: proc(
    pos: [2]f32,
    height: f32,
    icon: cstring,
    label: cstring,
    enabled := true,
) -> bool {
    rect := gfx.Rect{pos.x, pos.y, icon_button_width(label), height}

    held := enabled && gui_button_held(touch_area(rect))
    gfx.draw_pill(rect, pill_gray if held else pill_dark)
    draw_centered_icon(
        icon,
        {pos.x + ICON_BUTTON_PADDING, pos.y, ICON_SIZE, height},
        icon_color if enabled else text_color_disabled,
    )
    draw_label(
        pixel_fonts.label,
        label,
        pos + {ICON_BUTTON_PADDING + ICON_SIZE + ICON_BUTTON_GAP, (height - LABEL_SIZE) / 2},
        text_color_white if enabled else text_color_disabled,
        1,
    )

    return enabled && gui_button(touch_area(rect))
}

ICON_BUTTON_PADDING :: 10 // left of the icon and right of the label
ICON_BUTTON_GAP :: 5 // between the icon and the label

// How wide gui_icon_button draws the label, to lay a few of them out before drawing
icon_button_width :: proc(label: cstring) -> f32 {
    return 2 * ICON_BUTTON_PADDING + ICON_SIZE + ICON_BUTTON_GAP + measure_label(pixel_fonts.label, label, 1).x
}


// One of a few options, the selected one is a yellow pill on a dark track. Dimmed and dead when not enabled.
gui_segmented :: proc(rect: gfx.Rect, labels: []cstring, selected: int, enabled := true) -> (int, bool) {
    gfx.draw_pill(rect, pill_dark)

    segment_width := rect.width / f32(len(labels))
    for label, index in labels {
        segment := gfx.Rect{rect.x + f32(index) * segment_width, rect.y, segment_width, rect.height}

        if index == selected {
            // Inset so the track shows around it, the radius shrinks by as much and the ends stay concentric
            INSET :: 2
            fill := pill_yellow if enabled else text_color_disabled
            gfx.draw_pill({segment.x + INSET, segment.y + INSET, segment.width - 2 * INSET, segment.height - 2 * INSET}, fill)
            draw_centered_label(label, segment, text_color_dark)
        } else {
            draw_centered_label(label, segment, text_color_light if enabled else text_color_disabled)
            if enabled && gui_button(touch_area(segment)) do return index, true
        }
    }

    return selected, false
}


STEPPER_BUTTON_WIDTH :: 44 // the - and the +, the value between them
STEPPER_VALUE_PADDING :: 4 // either side of the widest value, between it and the - and the +

// A stepper as wide as its widest value, widest, it keeps its width as it steps
stepper_width :: proc(widest: f32) -> f32 {
    return 2 * (STEPPER_BUTTON_WIDTH + STEPPER_VALUE_PADDING) + widest
}

// The - and + around label, times puts a × after it. Returns the steps taken or reset when the label is
// double clicked. With menu the label opens a menu instead, a caret after it like a dropdown's, the caller
// draws the menu. Dimmed and dead when not enabled.
gui_stepper_buttons :: proc(
    rect: gfx.Rect,
    label: cstring,
    times := false,
    menu := false,
    enabled := true,
) -> (
    steps: f32,
    reset: bool,
) {
    gfx.draw_pill(rect, pill_dark)

    minus := gfx.Rect{rect.x, rect.y, STEPPER_BUTTON_WIDTH, rect.height}
    plus := gfx.Rect{rect.x + rect.width - STEPPER_BUTTON_WIDTH, rect.y, STEPPER_BUTTON_WIDTH, rect.height}

    if !enabled {
        draw_centered_icon(ICON_MINUS, minus, text_color_disabled)
        draw_centered_label(label, rect, text_color_disabled)
        draw_centered_icon(ICON_PLUS, plus, text_color_disabled)
        return
    }

    draw_centered_icon(ICON_MINUS, minus, icon_color)
    if times {
        // The larger × centred on the same line as the digits, the pair centred together
        TIMES :: "×"
        label_width := measure_label(pixel_fonts.label, label, 1).x
        times_width := measure_label(pixel_fonts.label_times, TIMES).x
        x := rect.x + (rect.width - label_width - times_width) / 2
        y := rect.y + (rect.height - LABEL_SIZE) / 2
        draw_label(pixel_fonts.label, label, {x, y}, text_color_white, 1)
        draw_label(pixel_fonts.label_times, TIMES, {x + label_width, y - (LABEL_TIMES_SIZE - LABEL_SIZE) / 2}, text_color_white)
    } else if menu {
        // The caret after the value, the pair centred together
        label_width := measure_label(pixel_fonts.label, label, 1).x
        x := rect.x + (rect.width - label_width - DROPDOWN_LABEL_GAP - ICON_SIZE) / 2
        draw_label(pixel_fonts.label, label, {x, rect.y + (rect.height - LABEL_SIZE) / 2}, text_color_white, 1)
        caret := gfx.Rect{x + label_width + DROPDOWN_LABEL_GAP, rect.y, ICON_SIZE, rect.height}
        draw_centered_icon(ICON_CARET_DOWN, caret, icon_color)
    } else {
        draw_centered_label(label, rect, text_color_white)
    }
    draw_centered_icon(ICON_PLUS, plus, icon_color)

    if gui_button_repeat(touch_area(minus)) do return -1, false
    if gui_button_repeat(touch_area(plus)) do return 1, false

    stepper := &gui.stepper

    // Double clicking the value between the buttons puts it back to the default, both clicks on this stepper.
    // A menu's value opens the menu.
    DOUBLE_CLICK_TIME :: 400 * time.Millisecond
    value := touch_area({minus.x + minus.width, rect.y, plus.x - minus.x - minus.width, rect.height})
    if !menu && gui_button(value) {
        now := time.tick_now()
        double_click := stepper.click_rect == rect && time.tick_diff(stepper.last_click, now) < DOUBLE_CLICK_TIME
        stepper.last_click = now
        stepper.click_rect = rect
        if double_click do return 0, true
    }

    // Scrolling over the stepper steps too, trackpads scroll in fractions so add them up to whole steps.
    // Only the stepper under the mouse keeps the fraction, with a few on a sheet.
    if gfx.point_in_rect(gfx.mouse_position(), touch_area(rect)) && gui_takes_input() {
        if stepper.scroll_rect != rect {
            stepper.scroll = 0
        }

        stepper.scroll_rect = rect
        stepper.scroll += gfx.mouse_wheel()
        steps = math.trunc(stepper.scroll)
        stepper.scroll -= steps
    } else if stepper.scroll_rect == rect {
        stepper.scroll = 0
    }

    return steps, false
}


draw_centered_label :: proc(label: cstring, rect: gfx.Rect, color: gfx.Color) {
    width := measure_label(pixel_fonts.label, label, 1).x
    draw_label(pixel_fonts.label, label, {rect.x + (rect.width - width) / 2, rect.y + (rect.height - LABEL_SIZE) / 2}, color, 1)
}
