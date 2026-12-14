// Copyright (C) 2025  Davorin Šego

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
import "core:math/linalg"
import "core:time"

import "../core"
import "../gfx"

// How much of the strobe's bloom is added over it, see glow.odin
BLOOM_STRENGTH :: 0.2

// The stripes shaped from the sine, off a hard square wave. Motion blur averages the pattern over its
// movement since the previous frame, so a fast track doesn't alias: vernier's outer track still shows around
// 25 cents off, half a stripe a frame at 120 Hz, and from 16 cents at 60 Hz, and turns the wrong way without
// it. The noisy tail it used to gray fades by the slots now. -define:MOTION_BLUR=false to try without it.
STROBE_BLUR :: true
MOTION_BLUR :: #config(MOTION_BLUR, true)

// With the Retro glow on, in silence the whole strobe can rest dimmer and grayer, like a mechanical strobe's disc
// while its lamp is out, and whatever sounds lights it, a note or not, the stripes say which, see strobe_lit.
// Off at 1 and 1, the strobe as lit at rest as with sound: at 0.5 and 0.3 its brightness and color changing
// with the level drew the eye off the stripes. -define:STROBE_REST_LIGHTNESS and STROBE_REST_SATURATION to
// try others.
STROBE_REST_LIGHTNESS :: f32(#config(STROBE_REST_LIGHTNESS, 1.0))
STROBE_REST_SATURATION :: f32(#config(STROBE_REST_SATURATION, 1.0))

// The lamp by the input's level, the level meter's: at rest up to the first, fully lit from the second, by the
// dB in between. The first is where the scope's wave goes flat. Lit by how sure the stripes are instead, a
// fast run stayed dark, no note in it lasts long enough for its stripes, and every note played dropped the
// strobe to rest as the tracks started over. -define:STROBE_LIT_FROM_DBFS and STROBE_LIT_FULL_DBFS to try others.
STROBE_LIT_FROM_DBFS :: f32(#config(STROBE_LIT_FROM_DBFS, -54.0))
STROBE_LIT_FULL_DBFS :: f32(#config(STROBE_LIT_FULL_DBFS, -30.0))

// The lamp eases toward the level, up over the first and down over the second, a filament warming and its glow
// dying down: about a third of the way is left after that long. Up at once, every dB the playing rose by showed
// as a jump and the strobe shimmered between the two levels above. Down slowly, the gaps between notes don't
// flicker. Up over 200 felt sluggish, down over 800 the strobe stayed lit too long after a stopped note. 0 goes
// with the level. -define:STROBE_LIT_RISE_MS and STROBE_REST_SAG_MS to try others.
STROBE_LIT_RISE_MS :: f32(#config(STROBE_LIT_RISE_MS, 100))
STROBE_REST_SAG_MS :: f32(#config(STROBE_REST_SAG_MS, 400))

StrobeDisplay :: struct {
    background:      gfx.Color,

    // what the glow's render targets hold and at which of their versions, see draw_strobe_display
    glow_drawn:      GlowFrame,
    glow_version:    int,

    // per band phase drawn in the previous frame, for the motion blur, see strobe_tracks
    band_drawn_phases: [core.MAX_BANDS]f32,
    // when the tracks were last drawn, another display may have shown in between, see strobe_tracks
    tracks_tick:     time.Tick,
    // how they were turned, a change starts them over, see strobe_tracks
    tracks_mode:     core.StrobeMode,

    // The track whose sheet is open, outlined while the others dim. selection fades it in and out with
    // the sheet, 0 is no selection.
    selected_track:  int,
    selection:       f32,

    // How lit the whole strobe was when last drawn and when, it sags to rest from there, see strobe_lit
    lit:             f32,
    lit_tick:        time.Tick,
}

// The strobe in the glow's render targets, drawn again as it is while it's the same, see draw_strobe_display
GlowFrame :: struct {
    rect:       gfx.Rect,
    turned:     bool,
    scale:      f32,
    background: gfx.Color,
    tracks:     StrobeTracks,
}

// Each track's uniforms from the centre outwards. A track too high for the sample rate is drawn dark, like a
// partial too quiet to show, see core.run_phase_detection.
StrobeTracks :: struct {
    uniforms: [core.MAX_BANDS]gfx.StrobeUniforms,
    count:    int,
}

// Where the tracks go in the strobe, the drawing and strobe_track_at share it
StrobeGeometry :: struct {
    y:                f32, // top of the outermost track
    curvature_radius: f32, // outer radius of the innermost track, each track further out is a band_height larger
    band_height:      f32,
    period_count:     f32, // how many strobe periods fit in a circle
    density:          f32, // period_count is this many times the desktop's, see strobe_density
    shape:            StrobeShape, // flat tracks are straightened, stacked from y down
}

// A curved track's or a wheel's ring's quad is placed this far down from the track's slot, the shader draws
// the arc from the top of its quad. A flat one is at the top of its slot.
CURVED_TRACK_DROP :: 10

// Between the tracks, a track is this much thinner than band_height, as in the strobe shader
STROBE_TRACK_GAP :: 4

// Curved tracks start this far down from the strobe's top. Five go up nearly to the top: the arcs drop towards the
// sides and the 1× track's label would land under the strobe's bottom, here it's about as far from the bottom as
// the outer arc is from the top at the desktop's width. -define:CURVED_FIVE_TRACKS_TOP to try others.
CURVED_TRACKS_TOP :: 32
CURVED_FIVE_TRACKS_TOP :: f32(#config(CURVED_FIVE_TRACKS_TOP, -2))

// The wheel's dark hub and its rings, and how far out three rings reach. A fourth and a fifth ring stay inside
// that, the hub gets smaller.
WHEEL_HUB_RADIUS :: 64
WHEEL_RING_WIDTH :: 26
WHEEL_RADIUS :: WHEEL_HUB_RADIUS + 3 * WHEEL_RING_WIDTH

// The desktop tracks' circle and how much of it shows across the window
DESKTOP_TRACKS_RADIUS :: 440.0
DESKTOP_TRACKS_PERIODS :: 12.0

// A phone's strobe is scaled up and narrower, it shows a thinner slice of a larger circle and only a
// stripe or two of the desktop's pattern. The periods are packed tighter to show as many across as the
// desktop, a whole number of them so the circle stays seamless, and never fewer than the desktop's.
strobe_density :: proc(half_width, radius: f32) -> f32 {
    visible_angle :: proc(half_width, radius: f32) -> f32 {
        return math.asin(min(half_width / radius, 1))
    }
    desktop := visible_angle(STROBE_WIDTH / 2, DESKTOP_TRACKS_RADIUS)
    periods := math.round(DESKTOP_TRACKS_PERIODS * desktop / visible_angle(half_width, radius))
    return max(periods, DESKTOP_TRACKS_PERIODS) / DESKTOP_TRACKS_PERIODS
}

// The strobe is drawn in a frame of its own, upright: the tracks across it with the disc's hub below,
// hidden under the panel. With the panel beside the strobe the frame is set into the strobe's pane a
// quarter turn anticlockwise, its top along the pane's left edge and its bottom against the panel, so the
// hub hides behind the panel again. The disc turns the same way, so the stripes climb when sharp.
strobe_upright :: proc(pane: gfx.Rect, turned: bool) -> gfx.Rect {
    if !turned do return pane

    return {0, 0, pane.height, pane.width}
}

// Where a rect of the upright frame lands in the pane
strobe_pane_rect :: proc(pane: gfx.Rect, turned: bool, rect: gfx.Rect) -> gfx.Rect {
    if !turned do return rect

    return {pane.x + rect.y, pane.y + pane.height - rect.x - rect.width, rect.height, rect.width}
}

// Where a point of the upright frame lands in the pane
strobe_pane_point :: proc(pane: gfx.Rect, turned: bool, point: [2]f32) -> [2]f32 {
    if !turned do return point

    return {pane.x + point.y, pane.y + pane.height - point.x}
}

// A point of the pane in the upright frame, for a tap on a track
strobe_upright_point :: proc(pane: gfx.Rect, turned: bool, point: [2]f32) -> [2]f32 {
    if !turned do return point

    return {pane.y + pane.height - point.y, point.x - pane.x}
}

// The tracks are laid out for the desktop size and scaled by scale, then aligned to the bottom of rect,
// a taller rect only extends the background upwards (e.g. behind the notch). rect is the upright frame.
// Flat tracks fill the strobe, each is the top of a curved track's arc, with the stripes as wide.
// The centre of the circles in rect upright, the same as strobe_tracks gives the strobe shader, the tap
// targets and the labels go round it
strobe_center :: proc(geometry: StrobeGeometry, rect: gfx.Rect, band_count: int) -> [2]f32 {
    outer_radius := geometry.curvature_radius + geometry.band_height * f32(band_count - 1)
    return {rect.x + 0.5 * rect.width, geometry.y + CURVED_TRACK_DROP + outer_radius}
}

strobe_geometry :: proc(shape: StrobeShape, rect: gfx.Rect, scale: f32, band_count: int) -> (geometry: StrobeGeometry) {
    geometry.shape = shape
    geometry.y = rect.y + rect.height - scale * STROBE_HEIGHT

    switch shape {
    case .WHEEL:
        // Turned in a pane wider than tall, the strobe's depth runs across the pane and its height is less, the
        // whole wheel shrinks to fit that
        fit := min(1, rect.width / (scale * STROBE_HEIGHT))
        innermost := min(WHEEL_HUB_RADIUS + WHEEL_RING_WIDTH, WHEEL_RADIUS - WHEEL_RING_WIDTH * f32(band_count - 1))
        geometry.curvature_radius = innermost * scale * fit
        geometry.band_height = WHEEL_RING_WIDTH * scale * fit

        // Centred in the strobe however many rings it has, the outer ring's top drops in from geometry.y
        outer_radius := geometry.curvature_radius + geometry.band_height * f32(band_count - 1)
        middle := rect.y + rect.height - 0.5 * scale * STROBE_HEIGHT
        geometry.y = middle - outer_radius - CURVED_TRACK_DROP


        // Fewer periods turn faster, the wheel drifts as many stripes a second as the tracks
        geometry.period_count = 4
        geometry.density = geometry.period_count / DESKTOP_TRACKS_PERIODS
        return
    case .CURVED:
        geometry.y += (CURVED_FIVE_TRACKS_TOP if band_count > 4 else CURVED_TRACKS_TOP) * scale
        geometry.band_height = (50 if band_count > 3 else 66) * scale
    case .FLAT:
        geometry.band_height = scale * STROBE_HEIGHT / f32(max(band_count, 1))
    }

    // The desktop's circle for the curved tracks and the flat ones, the top of its arc, whatever the width
    // shows of it
    geometry.curvature_radius = DESKTOP_TRACKS_RADIUS * scale
    geometry.density = strobe_density(rect.width / 2, geometry.curvature_radius)
    geometry.period_count = DESKTOP_TRACKS_PERIODS * geometry.density
    return
}

// The track under point, -1 for none. The tracks are concentric, the gap outside a track counts as part
// of it, so the whole ring from one track to the next is its touch area. Flat ones are stacked. The
// layout's strobe pane, scale and quarter turn as the strobe is drawn, see strobe_upright.
strobe_track_at :: proc(shape: StrobeShape, layout: Layout, band_count: int, point: [2]f32) -> int {
    pane, scale, turned := layout.strobe, layout.strobe_scale, layout.strobe_turned
    if !gfx.point_in_rect(point, pane) do return -1

    rect := strobe_upright(pane, turned)
    upright_point := strobe_upright_point(pane, turned, point)
    geometry := strobe_geometry(shape, rect, scale, band_count)

    if shape == .FLAT {
        // The first track is the bottom one
        order := int(math.floor((upright_point.y - geometry.y) / geometry.band_height))
        if order < 0 || order >= band_count do return -1

        return band_count - 1 - order
    }

    distance := linalg.length(upright_point - strobe_center(geometry, rect, band_count))

    track := int(math.ceil((distance - geometry.curvature_radius) / geometry.band_height))
    if track < 0 || track >= band_count do return -1

    return track
}


init_strobe_display :: proc(background: u32) -> (self: StrobeDisplay) {
    self.background = gfx.hex(background)
    return
}

// The filter the lamp shines through, the hue scaled up to full brightness and squared to saturate it
// (FF6767 -> 1.0, 0.16, 0.16). The same for the whole strobe, so the shader gets it ready made.
glow_filter :: proc(color: u32) -> [3]f32 {
    rgb := gfx.normalize_color(gfx.hex(color)).rgb
    filter := rgb / max(rgb.r, rgb.g, rgb.b, 0.001)
    return filter * filter
}

// The share of the lamp's light the dark stripes pass, as in the strobe shader
GLOW_DARK_TRANSMISSION :: 0.3

// The filter that lands the lamp on a color in the middle of its light: the shader's exposure curve,
// 1 - exp(-exposure * filter), run backwards per channel. Toward the hotspot it's a little paler and toward the
// edges darker, the lamp's light and shade over the color. By note's, every note's hue lands on its own
// instead of the curve washing them all toward pale.
landing_filter :: proc(color: u32, exposure: f32) -> [3]f32 {
    MIDDLE_LAMP :: 0.8 // between the edges' 0.6 and the hotspot's 1, see the strobe shader
    MAX_CHANNEL :: 0.97 // a full channel would need an endless filter

    filter: [3]f32
    for channel, index in gfx.normalize_color(gfx.hex(color)).rgb {
        filter[index] = -math.ln(1 - min(channel, MAX_CHANNEL)) / (MIDDLE_LAMP * exposure)
    }
    return filter
}

// How lit the whole strobe is, 0 at rest to 1: eased toward the input's level, see STROBE_LIT_FROM_DBFS and
// STROBE_LIT_RISE_MS, also over the time another display showed. At rest in the end, a dark strobe's glow is
// drawn again as it was.
strobe_lit :: proc(self: ^StrobeDisplay, pitch: core.PitchInfo) -> f32 {
    // Nothing measured yet, e.g. without an input, would read as full scale, see gui_level_meter
    level: f32
    if pitch.measured {
        above := pitch.rms_dbfs - STROBE_LIT_FROM_DBFS
        level = clamp(above / (STROBE_LIT_FULL_DBFS - STROBE_LIT_FROM_DBFS), 0, 1)
    }

    elapsed_ms := f32(time.duration_milliseconds(time.tick_since(self.lit_tick)))
    self.lit_tick = time.tick_now()

    ease_ms := STROBE_LIT_RISE_MS if level > self.lit else STROBE_REST_SAG_MS
    left: f32
    if ease_ms > 0 {
        left = math.exp(-elapsed_ms / ease_ms)
    }
    self.lit = level + (self.lit - level) * left

    if level == 0 && self.lit < 0.001 do self.lit = 0

    return self.lit
}

// Lift the background a little, as if some lamp light scatters behind the whole disc.
// Based on the darkest stripe, the dark stripes of the outer band away from the hotspot,
// mirrors the light model in the strobe shader. lightness and saturation are the strobe's, the scattered light
// rests with it.
glow_background :: proc(background: gfx.Color, glow: GlowParams, lightness, saturation: f32) -> gfx.Color {
    MIN_LAMP :: 0.6
    BACKGROUND_LIFT :: 0.25

    filter := glow_filter(glow.dark_color) * glow.dark_level

    darkest: [3]f32
    for channel, index in filter {
        darkest[index] = 1 - math.exp(-GLOW_DARK_TRANSMISSION * MIN_LAMP * glow.exposure * channel)
    }

    luma := darkest.r * 0.299 + darkest.g * 0.587 + darkest.b * 0.114
    darkest = lightness * linalg.lerp([3]f32{luma, luma, luma}, darkest, glow.saturation * saturation)

    base := gfx.normalize_color(background).rgb
    lifted := linalg.min(base + BACKGROUND_LIFT * darkest, 1)
    return gfx.color_from_normalized({lifted.r, lifted.g, lifted.b, 1})
}

// See strobe_geometry for the tracks' layout. In the layout's strobe pane at its scale, turned sets the
// strobe into it a quarter turn, see strobe_upright. pitch is the latest detection, its level lights the strobe.
draw_strobe_display :: proc(
    self: ^StrobeDisplay,
    targets: ^GlowTargets,
    layout: Layout,
    bands: []core.PhaseBand,
    lock_in: ^core.StrobeLockIn,
    pitch: core.PitchInfo,
    config: ^Config,
) {
    rect, scale, turned := layout.strobe, layout.strobe_scale, layout.strobe_turned
    shape := config.strobe_shape
    upright := strobe_upright(rect, turned)
    geometry := strobe_geometry(shape, upright, scale, len(bands))
    band_height := geometry.band_height

    // The colorway and the glow as the config has them, a change shows the next frame
    colors := strobe_colors(config)
    glow_enabled := config.strobe_glow
    glow := glow_params(config)

    // With the rest values under 1, dimmer and grayer at rest, up to the full colors with the input's level. It's
    // the glow's lamp that rests, without the glow the flat colors are as lit as ever.
    lit: f32 = 1
    if glow_enabled do lit = strobe_lit(self, pitch)

    lightness := math.lerp(STROBE_REST_LIGHTNESS, 1, lit)
    saturation := math.lerp(STROBE_REST_SATURATION, 1, lit)

    // Shared by all bands, strobe_tracks fills in the rest
    uniforms := gfx.StrobeUniforms {
        band_height     = band_height,
        strobe_blur     = i32(STROBE_BLUR),
        motion_blur     = i32(MOTION_BLUR),
        glow            = i32(glow_enabled),
        flat_track      = i32(shape == .FLAT),
        // The display's pixels in the strobe's points, drawn straight or through the glow's targets
        min_edge_width  = MIN_EDGE_PIXELS / gfx.dpi_scale(),
        // The wheel is lit evenly all around, the tracks only show the top of the disc
        glow_spread     = 1000.0 if shape == .WHEEL else 0.45,
        glow_exposure   = glow.exposure,
        glow_saturation = glow.saturation,
        lightness       = lightness,
        saturation      = saturation,
        color_a         = gfx.normalize_color(gfx.hex(colors.x)),
        color_b         = gfx.normalize_color(gfx.hex(colors.y)),
        // The inner edge of the innermost track and the outer edge of the outermost
        min_radius      = geometry.curvature_radius - band_height,
        max_radius      = geometry.curvature_radius + band_height * f32(len(bands) - 1),
    }
    if config.strobe_colorway == .BY_NOTE {
        uniforms.glow_filter.rgb = landing_filter(colors.x, glow.exposure)
        uniforms.glow_dark_filter.rgb = landing_filter(colors.y, GLOW_DARK_TRANSMISSION * glow.exposure)
    } else {
        uniforms.glow_filter.rgb = glow_filter(glow.color)
        uniforms.glow_dark_filter.rgb = glow_filter(glow.dark_color) * glow.dark_level
    }
    uniforms.highlight_color = gfx.normalize_color(accent_color)
    tracks := strobe_tracks(self, upright, bands, lock_in, config, uniforms, geometry)

    if glow_enabled {
        // Render the strobe offscreen so the bright parts can bloom over the surroundings. A dark strobe
        // stays the same from frame to frame, what the render targets hold is drawn again.
        ensure_glow_targets(targets, {rect.width, rect.height})
        background := glow_background(self.background, glow, lightness, saturation)
        frame := GlowFrame{rect, turned, targets.scale, background, tracks}

        if frame != self.glow_drawn || self.glow_version != targets.version || gfx.last_frame_dropped() {
            gfx.begin_render_target(targets.scene_rt, frame.background, {rect.x, rect.y}, targets.scale)
            draw_strobe_tracks(self, &tracks, rect, turned)
            gfx.end_render_target()

            render_bloom(targets)
            self.glow_drawn = frame
            self.glow_version = targets.version
        }
    }

    gfx.begin_scissor(rect)
    defer gfx.end_scissor()

    if glow_enabled {
        gfx.set_blend_mode(.REPLACE)
        gfx.draw_render_target(targets.scene_rt, rect)

        // Add the bloom on top, the light spills into the gaps and the dark background
        gfx.set_blend_mode(.ADD)
        strength := u8(BLOOM_STRENGTH * 255)
        gfx.draw_render_target(targets.bloom_rt[0], rect, {strength, strength, strength, 255})
        gfx.set_blend_mode(.ALPHA)
    } else {
        gfx.draw_rect({rect.x, rect.y}, {rect.width, rect.height}, self.background)
        draw_strobe_tracks(self, &tracks, rect, turned)
    }

    if config.strobe_mode == .HARMONIC && (config.partial_labels != .NONE || config.show_band_cents) {
        for band, band_index in bands {
            visibility := tracks.uniforms[band_index].visibility
            draw_track_label(rect, turned, upright, band, visibility, band_index, len(bands), geometry, config)
        }
    }
}

// From the strobe's right edge to a track's partial, and from its left edge to its cents, turned from the top and
// the bottom
TRACK_PARTIAL_INSET :: 12
TRACK_CENTS_INSET :: 16

// The track's partial, e.g. 1×, 2×: on the right, on the curve of a curved track a little in from the edge or
// in the middle of a flat one, and on the top of a wheel's ring, where the ring runs level and the labels of
// the rings stack in a column. The cents on the left, as bright as the track's stripes, visibility. Turned, the
// right is the pane's top and the left its bottom: the labels sit along them over the ends of their tracks,
// upright.
draw_track_label :: proc(
    pane: gfx.Rect,
    turned: bool,
    upright: gfx.Rect,
    band: core.PhaseBand,
    visibility: f32,
    band_index, band_count: int,
    geometry: StrobeGeometry,
    config: ^Config,
) {
    label_height := pixel_fonts.band_label.size
    label_y, on_ring := track_label_y(upright, band_index, band_count, geometry)

    // Turned, the middle of the label across the pane
    label_x := pane.x + label_y + 0.5 * label_height

    // How far off this partial is, once its fit has a reading since the pluck and only as far out as the readout
    // reads, another note leaking into a locked note's track is no reading of the partial. The fit stops as the
    // stripes fade, its last reading stays, muted with the dark track until the next pluck or note. Right
    // aligned on the decimal point like the readout, the digits don't shift as the value changes. To a
    // hundredth under 10 like the readout, see HUNDREDTHS_SPIN_RATE.
    if config.show_band_cents && band.rate_time_s > 0 && abs(band.err_cents) <= core.READOUT_RANGE_CENTS {
        font := pixel_fonts.band_label
        width := measure_label(font, "-00.0").x
        to_hundredth := reads_hundredths(config) && abs(band.err_cents) < HUNDREDTHS_UNDER_CENTS
        text := fmt.ctprintf("%+.2f", band.err_cents) if to_hundredth else fmt.ctprintf("%+.1f", band.err_cents)
        position := [2]f32{upright.x + TRACK_CENTS_INSET + width, label_y}
        if turned {
            position = {label_x + 0.5 * width, pane.y + pane.height - TRACK_CENTS_INSET - label_height}
        }

        draw_text_right(font.font, text, position, font.size, 0, lerp_color(text_color_muted, accent_color, visibility))
    }

    if config.partial_labels == .NONE do return

    if geometry.shape == .WHEEL {
        draw_strobe_partial_label(strobe_pane_point(pane, turned, on_ring), config.partial_labels, band, centered = true)
    } else if turned {
        draw_strobe_partial_label({label_x, pane.y + TRACK_PARTIAL_INSET + 0.5 * label_height}, config.partial_labels, band, centered = true)
    } else {
        draw_strobe_partial_label({upright.x + upright.width - TRACK_PARTIAL_INSET, label_y}, config.partial_labels, band)
    }
}

// How far the turned strobe's labels reach in from the pane's top, the partials, and from its bottom, the cents.
// 0 where there are none, a wheel's partials are on its rings. The tuning arrows stay clear of them.
turned_label_reach :: proc(config: ^Config) -> (top, bottom: f32) {
    if config.strobe_mode != .HARMONIC do return

    label_height := pixel_fonts.band_label.size
    if config.partial_labels != .NONE && config.strobe_shape != .WHEEL {
        top = TRACK_PARTIAL_INSET + label_height
    }
    if config.show_band_cents {
        bottom = TRACK_CENTS_INSET + label_height
    }
    return
}

// The top of a track's labels in the upright strobe, and on a wheel the middle of the label on its ring
track_label_y :: proc(
    upright: gfx.Rect,
    band_index, band_count: int,
    geometry: StrobeGeometry,
) -> (
    label_y: f32,
    on_ring: [2]f32,
) {
    band_height := geometry.band_height
    label_height := pixel_fonts.band_label.size

    // The middle of a track down from its top, see STROBE_TRACK_GAP
    track_middle := 0.5 * (band_height - STROBE_TRACK_GAP)

    // Tracks counted from the top, and the track's outer edge, the innermost one's on the curvature radius
    order := band_count - 1 - band_index
    radius := geometry.curvature_radius + band_height * f32(band_index)

    switch geometry.shape {
    case .CURVED:
        // From the centre of the circles across to the label, and up to the track there
        // A pane wider than the outer track, past STROBE_MAX_SCALE, has the label at the track's end
        across := min(0.5 * upright.width - 28, radius)
        up := math.sqrt(radius * radius - across * across)
        label_y = geometry.y + band_height * (f32(order) + 0.6) + radius - up
    case .FLAT:
        label_y = geometry.y + band_height * f32(order) + track_middle - 0.5 * label_height
    case .WHEEL:
        center := strobe_center(geometry, upright, band_count)
        on_ring = {center.x, center.y - (radius - track_middle)}
        label_y = on_ring.y - 0.5 * label_height
    }
    return
}

// The shadow's rounded rectangle is on the strobe's sides and a little past its top and bottom, so those
// are a little less dark. The shade reaches 2 points under the strobe, onto the panel.
SHADOW_TOP :: 4
SHADOW_BOTTOM :: 4
SHADOW_OVERHANG :: 2

// The inner shadow that sets the strobe into the window, over the trace and the scope's views too
draw_strobe_shadow :: proc(strobe: gfx.Rect) {
    shape := gfx.Rect{strobe.x, strobe.y - SHADOW_TOP, strobe.width, strobe.height + SHADOW_TOP + SHADOW_BOTTOM}
    draw_inner_shadow(strobe, shape)
}

// Just the bottom edge of the shadow, ending at bottom, where something covers the strobe from below
// like the settings sheet. The sides of the shape are far out, the whole shadow has darkened them already.
draw_strobe_bottom_shadow :: proc(strobe: gfx.Rect, bottom: f32) {
    EDGE :: 24 // enough for the darkening, the shade has faded out above it
    FAR :: 1000
    area := gfx.Rect{strobe.x, bottom + SHADOW_OVERHANG - EDGE, strobe.width, EDGE}
    shape := gfx.Rect{strobe.x - FAR, area.y - FAR, strobe.width + 2 * FAR, bottom + SHADOW_BOTTOM - area.y + FAR}
    draw_inner_shadow(area, shape)
}

// Shades area along the inside of the rounded rectangle shape, see src/shaders/vulkan/shadow.frag
draw_inner_shadow :: proc(area: gfx.Rect, shape: gfx.Rect) {
    uniforms := gfx.ShadowUniforms {
        shape = {shape.x - area.x, shape.y - area.y, shape.x + shape.width - area.x, shape.y + shape.height - area.y},
        size  = {area.width, area.height},
    }
    gfx.begin_shader(.SHADOW)
    defer gfx.end_shader()
    gfx.set_shader_uniforms(.SHADOW, &uniforms)
    gfx.draw_shader_quad(area)
}

// The shader draws amp * sin(phase), an edge spans about 2 / amp radians of the strobe phase. The edges
// stay this sharp while a note fades, the stripes dim like a lamp's, and soften off the note, see
// narrow_band_gain. Sharper gets jagged.
STROBE_AMP :: 50.0

// An edge is never narrower than this many of the display's pixels. A thinner one moves in steps across the
// pixels, along a slanted edge the steps crawl along it and the turning stripes drag, the curved tracks and the
// wheel felt rough where the flat ones slid. On a Retina screen the 1× track's edges are about 3 pixels wide, the
// higher tracks' a pixel or less. -define:MIN_EDGE_PIXELS=0.0 leaves them all as STROBE_AMP has them.
MIN_EDGE_PIXELS :: f32(#config(MIN_EDGE_PIXELS, 1.0))

// A track off its partial fades as it did when the bands were narrow: a Blackman window a bin of this many
// cents of the track's own partial, so a harmonic note's tracks fade alike. Half a bin off is 1 dB down, a
// bin 4.5, two bins 20, three are its null.
NARROW_BAND_CENTS :: 25

// Vernier tracks all hear the note, the faster ones fade by their speed instead, as they used to: the first
// track between these cents, each faster one as much sooner as it turns faster, the 4× one gone at a quarter of
// the end. At 10 to 80 the top two were gone at 20 to 30 cents. At 200 the 4× one still shows at 25 cents, soft
// and smeared by its speed, and the first track's own off-note fade ends them all by 75.
// -define:VERNIER_FADE_FROM_CENTS and VERNIER_FADE_TO_CENTS to try others.
VERNIER_FADE_CENTS :: [2]f32{#config(VERNIER_FADE_FROM_CENTS, 25), #config(VERNIER_FADE_TO_CENTS, 200)}

// How much of a track's stripes is left off its note, 1 on it, as much as one of the old narrow bands let
// through, see NARROW_BAND_CENTS. drift_cents is how far the track is off lately, see PhaseBand. The old bands'
// level was also the shader's amp, the edges went soft before the stripes faded, the stripes here soften by
// it too.
narrow_band_gain :: proc(drift_cents: f32) -> f32 {
    return math.pow(10, core.blackman_response_db(drift_cents / NARROW_BAND_CENTS) / 20)
}

// How much of a vernier track's stripes is left by its speed, 1 on the note, see VERNIER_FADE_CENTS.
// speed_ratio is how many times faster than the first track it turns.
vernier_speed_gain :: proc(drift_cents, speed_ratio: f32) -> f32 {
    vernier := VERNIER_FADE_CENTS
    return 1 - math.smoothstep(vernier[0], vernier[1], drift_cents * speed_ratio)
}

// The circular bands from the centre outwards, the lowest frequency is the bottom one
strobe_tracks :: proc(
    self: ^StrobeDisplay,
    strobe_rect: gfx.Rect,
    bands: []core.PhaseBand,
    lock_in: ^core.StrobeLockIn,
    config: ^Config,
    shared: gfx.StrobeUniforms,
    geometry: StrobeGeometry,
) -> (
    tracks: StrobeTracks,
) {
    mode := lock_in.mode
    stale := tracks_went_stale(self, mode)
    tracks.count = len(bands)

    for band, band_index in bands {
        uniforms := &tracks.uniforms[band_index]
        uniforms^ = shared

        // For concentric circles the radius expands as the bands move from the bottom up. Each vernier track
        // turns faster, its stripes are packed twice as tight as the one inside it.
        curvature_radius := geometry.curvature_radius + geometry.band_height * f32(band_index)
        period_count := geometry.period_count
        if mode == .VERNIER {
            period_count *= f32(u32(1) << u32(band_index))
        }

        order := len(bands) - 1 - band_index
        uniforms.bounding_rect = track_bounds(geometry, strobe_rect, order, curvature_radius)
        uniforms.curvature_radius = curvature_radius
        uniforms.period_count = period_count
        uniforms.time_stretch = band.time_stretch
        uniforms.norm_freq = band.norm_freq

        uniforms.phase, uniforms.phase_step = track_phase(self, band, band_index, lock_in, stale, geometry.density, period_count)

        gain := track_gain(bands, band_index, mode)

        // Off the note the edges go soft, the stripes a sine before they fade. Squared, as the gain alone
        // still leaves an edge a few percent of a stripe wide where they're half faded.
        uniforms.amp = STROBE_AMP * gain * gain
        uniforms.visibility = band.visibility

        // Without stripes the track looks the same whatever its phase and edges, and doesn't change from frame to
        // frame: the gain follows the noise
        if uniforms.visibility == 0 {
            uniforms.phase, uniforms.phase_step, uniforms.amp = 0, 0, 0
        }

        selected := band_index == self.selected_track
        uniforms.highlight = self.selection if selected else 0
        uniforms.dim = 0 if selected else self.selection
    }
    return
}

// Whether the phases drawn before are too old to carry on from, the strobe wasn't drawn for a while or is
// turned another way now
tracks_went_stale :: proc(self: ^StrobeDisplay, mode: core.StrobeMode) -> bool {
    stale := time.duration_seconds(time.tick_since(self.tracks_tick)) > core.STROBE_STALE_S
    self.tracks_tick = time.tick_now()

    // A vernier track's stripes are packed tighter than a harmonic one's, the phase drawn before doesn't carry
    // over
    if mode != self.tracks_mode {
        stale = true
    }

    self.tracks_mode = mode
    return stale
}

// The quad a track is drawn in, order counted from the top. A curved track's arc drops towards the sides, down
// to where its inner edge meets the sides of the strobe, a narrow arc is a whole ring. A wheel's ring is always
// whole, one wider than the strobe comes back in below the middle.
track_bounds :: proc(geometry: StrobeGeometry, strobe_rect: gfx.Rect, order: int, curvature_radius: f32) -> [4]f32 {
    band_height := geometry.band_height
    band_y := geometry.y + band_height * f32(order)
    half_width := strobe_rect.width / 2
    inner_radius := curvature_radius - band_height
    arc_height := 2 * curvature_radius
    if geometry.shape == .CURVED && inner_radius > half_width {
        arc_height = curvature_radius - math.sqrt(inner_radius * inner_radius - half_width * half_width)
    }
    height := min(strobe_rect.y + strobe_rect.height - band_y, arc_height + 4)
    if geometry.shape == .FLAT {
        height = band_height
    }

    return {strobe_rect.x, band_y, strobe_rect.width, height}
}

// The phase a track is drawn at and how far it moved since the previous frame for the motion blur. Keeps the
// phase drawn for the next frame.
track_phase :: proc(
    self: ^StrobeDisplay,
    band: core.PhaseBand,
    band_index: int,
    lock_in: ^core.StrobeLockIn,
    stale: bool,
    density: f32,
    period_count: f32,
) -> (
    phase: f32,
    phase_step: f32,
) {
    // The shader multiplies the phase by the period count, a denser pattern turns slower to drift as many
    // stripes a second as the desktop's. Drawn as of now, see strobe_phase_ahead.
    phase = (band.scaled_phase + core.strobe_phase_ahead(lock_in, band)) / density

    // The phase wrapped by whole turns, see core.STROBE_PHASE_WRAP, the drawn one goes with it and the step
    // stays what the stripes moved
    drawn_phase := &self.band_drawn_phases[band_index]
    wrap := core.STROBE_PHASE_WRAP / density
    drawn_phase^ += wrap * math.round((phase - drawn_phase^) / wrap)

    // Coming back to the strobe or turned another way, the stripes start where they are, the motion blur
    // doesn't sweep them from a phase seconds old or from another one
    if stale {
        drawn_phase^ = phase
    }

    // How far the strobe moved since the previous frame as drawn
    phase_step = phase - drawn_phase^
    drawn_phase^ = phase

    // The shader's sine of the phase times the period count, up to 64 turns times it is tens of thousands of
    // radians on the outer vernier tracks. Within a stripe the same, the GPU's fast sine is accurate near 0.
    phase = math.mod(phase, math.TAU / period_count)
    return
}

// How much of a track's stripes is left off the note. Vernier tracks show the first one's measurement.
track_gain :: proc(bands: []core.PhaseBand, band_index: int, mode: core.StrobeMode) -> f32 {
    band := bands[band_index]
    if mode != .VERNIER do return narrow_band_gain(band.drift_cents)

    first := bands[0]
    speed_ratio := band.speed / first.speed if first.speed != 0 else 1
    return narrow_band_gain(first.drift_cents) * vernier_speed_gain(first.drift_cents, speed_ratio)
}

// pane and turned are the strobe's, see strobe_upright
draw_strobe_tracks :: proc(self: ^StrobeDisplay, tracks: ^StrobeTracks, pane: gfx.Rect, turned: bool) {
    gfx.begin_shader(.STROBE)
    defer gfx.end_shader()

    for &uniforms in tracks.uniforms[:tracks.count] {
        // A curved track drops below the top of its quad, see CURVED_TRACK_DROP
        rect := uniforms.bounding_rect
        offset: f32 = 0 if uniforms.flat_track != 0 else CURVED_TRACK_DROP
        gfx.set_shader_uniforms(.STROBE, &uniforms)

        // The quad is laid out in the upright frame, it lands in the pane turned with it
        quad := strobe_pane_rect(pane, turned, {rect.x, rect.y + offset, rect.z, rect.w})
        if turned {
            gfx.draw_shader_quad_turned(quad)
        } else {
            gfx.draw_shader_quad(quad)
        }
    }
}
