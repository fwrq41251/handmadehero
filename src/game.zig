const std = @import("std");

const api = @import("game_api.zig");
const font = @import("font.zig");
const Tile = @import("world.zig").Tile;
const World = @import("world.zig").World;

const pixels_per_meter: f32 = 25.0;
const player_size: f32 = 1.2;
const player_half_size: f32 = player_size / 2.0;
const tile_size: f32 = 2.0;

pub const Color = struct {
    r: f32,
    g: f32,
    b: f32,
};

pub fn getTileColor(self: Tile) Color {
    return switch (self) {
        .floor => Color{ .r = 0.8, .g = 0.8, .b = 0.8 },
        .wall => Color{ .r = 0.2, .g = 0.2, .b = 0.2 },
        .stair_up => Color{ .r = 0.5, .g = 0.5, .b = 1.0 },
        .stair_down => Color{ .r = 1.0, .g = 0.5, .b = 0.5 },
    };
}
const WorldPosition = struct {
    tile_x: i32 = 0,
    tile_y: i32 = 0,
    layer_z: i32 = 0,
    offset_x: f32 = 0.0,
    offset_y: f32 = 0.0,

    fn move(self: *WorldPosition, delta_x: f32, delta_y: f32) void {
        self.offset_x += delta_x;
        self.offset_y += delta_y;
        self.recanonicalize();
    }

    fn recanonicalize(self: *WorldPosition) void {
        const delta_x: i32 = @intFromFloat(
            @floor(@as(f64, self.offset_x) / tile_size + 0.5),
        );
        const delta_y: i32 = @intFromFloat(
            @floor(@as(f64, self.offset_y) / tile_size + 0.5),
        );

        self.tile_x += delta_x;
        self.tile_y += delta_y;

        self.offset_x -= @as(f32, @floatFromInt(delta_x)) * tile_size;
        self.offset_y -= @as(f32, @floatFromInt(delta_y)) * tile_size;
    }
};

fn offsetPosition(
    position: WorldPosition,
    dx: f32,
    dy: f32,
) WorldPosition {
    var result = position;
    result.move(dx, dy);
    return result;
}

const PositionDelta = struct {
    x: f32,
    y: f32,
};

/// 返回 position 相对于 origin 的位移，单位为米，正 Y 向上。
fn getPositionDifference(position: WorldPosition, origin: WorldPosition) PositionDelta {
    // 先求整数差再转换为浮点数，保留大坐标附近的小距离精度。
    const tile_delta_x = @as(i64, position.tile_x) - @as(i64, origin.tile_x);
    const tile_delta_y = @as(i64, position.tile_y) - @as(i64, origin.tile_y);

    return .{
        .x = @as(f32, @floatFromInt(tile_delta_x)) * tile_size +
            (position.offset_x - origin.offset_x),
        .y = @as(f32, @floatFromInt(tile_delta_y)) * tile_size +
            (position.offset_y - origin.offset_y),
    };
}

pub const GameState = struct {
    tone_hz: f32 = 256.0,
    running_sample_index: u32 = 0,
    player_position: WorldPosition = .{
        .tile_x = 1,
        .tile_y = 7,
        .offset_x = 0.0,
        .offset_y = 0.0,
    },
    player_speed: f32 = 16.0,
    world: World,
};

fn getState(memory: *api.Memory) *GameState {
    std.debug.assert(memory.permanent_storage_size >= @sizeOf(GameState));
    const state: *GameState = @ptrCast(@alignCast(memory.permanent_storage));

    if (!memory.is_initialized) {
        state.* = .{ .world = undefined };

        const world_memory = memory.permanent_storage[(@sizeOf(GameState))..memory.permanent_storage_size];
        state.world = World.init(world_memory);
        memory.is_initialized = true;
    }
    return state;
}

pub export fn updateAndRender(memory: *api.Memory, input: *const api.Input, buffer: *api.OffScreenBuffer) callconv(.c) void {
    clearBackground(buffer);

    const state = getState(memory);

    movePlayer(state, input);

    const camera_position = state.player_position;
    drawTileMap(buffer, state, camera_position);
    drawPlayer(buffer, state, camera_position);
    drawDebugHud(buffer, state);
}

fn movePlayer(state: *GameState, input: *const api.Input) void {
    const controller: api.ControllerInput = input.controllers[0];

    const position = state.player_position;
    var new_position = position;

    var dx: f32 = 0.0;
    var dy: f32 = 0.0;
    if (controller.move_left.isDown()) {
        dx -= state.player_speed * input.delta_time;
    }
    if (controller.move_right.isDown()) {
        dx += state.player_speed * input.delta_time;
    }
    if (controller.move_up.isDown()) {
        dy += state.player_speed * input.delta_time;
    }
    if (controller.move_down.isDown()) {
        dy -= state.player_speed * input.delta_time;
    }
    new_position.move(dx, dy);

    const world = &state.world;

    const changed_tile =
        position.tile_x != new_position.tile_x or
        position.tile_y != new_position.tile_y;
    if (changed_tile) {
        const new_tile = world.getTile(new_position.tile_x, new_position.tile_y, new_position.layer_z);
        if (new_tile == Tile.stair_up) {
            new_position.layer_z += 1;
        } else if (new_tile == Tile.stair_down) {
            new_position.layer_z -= 1;
        }
    }
    if (canPlayerStandAt(world, new_position)) {
        state.player_position = new_position;
    }
}

fn canPlayerStandAt(world: *const World, position: WorldPosition) bool {
    const left_down_corner_tile = getCornerTile(world, position, -player_half_size, -player_half_size);
    const right_down_corner_tile = getCornerTile(world, position, player_half_size, -player_half_size);
    const left_up_corner_tile = getCornerTile(world, position, -player_half_size, player_half_size);
    const right_up_corner_tile = getCornerTile(world, position, player_half_size, player_half_size);

    return left_down_corner_tile.isWalkable() and right_down_corner_tile.isWalkable() and
        left_up_corner_tile.isWalkable() and right_up_corner_tile.isWalkable();
}

fn getCornerTile(world: *const World, position: WorldPosition, dx: f32, dy: f32) Tile {
    var corner = offsetPosition(position, dx, dy);
    const half_tile = tile_size / 2.0;

    // dx/dy 为正表示该轴的最大边，为负表示最小边。
    if (dx > 0 and corner.offset_x == -half_tile) corner.tile_x -= 1;
    if (dx < 0 and corner.offset_x == half_tile) corner.tile_x += 1;
    if (dy > 0 and corner.offset_y == -half_tile) corner.tile_y -= 1;
    if (dy < 0 and corner.offset_y == half_tile) corner.tile_y += 1;

    return world.getTile(corner.tile_x, corner.tile_y, position.layer_z);
}

fn drawPlayer(
    buffer: *api.OffScreenBuffer,
    state: *const GameState,
    camera_position: WorldPosition,
) void {
    const delta = getPositionDifference(state.player_position, camera_position);
    const min_x = delta.x - player_half_size;
    const min_y = delta.y - player_half_size;
    const max_x = delta.x + player_half_size;
    const max_y = delta.y + player_half_size;

    drawRectangleInMeters(buffer, min_x, min_y, max_x, max_y, 1.0, 0.0, 0.0);
}

fn drawTileMap(buffer: *api.OffScreenBuffer, state: *const GameState, camera_position: WorldPosition) void {
    const half_width_in_meter = @as(f32, @floatFromInt(buffer.width)) * 0.5 / pixels_per_meter;
    const half_height_in_meter = @as(f32, @floatFromInt(buffer.height)) * 0.5 / pixels_per_meter;
    const min_position = offsetPosition(camera_position, -half_width_in_meter, -half_height_in_meter);
    const max_position = offsetPosition(camera_position, half_width_in_meter, half_height_in_meter);
    const world = &state.world;

    // 包含窗口边缘的部分格子；最终由像素绘制函数裁剪。
    var tile_y = min_position.tile_y;
    while (tile_y <= max_position.tile_y) : (tile_y += 1) {
        var tile_x = min_position.tile_x;
        while (tile_x <= max_position.tile_x) : (tile_x += 1) {
            const tile = world.getTile(tile_x, tile_y, camera_position.layer_z);
            const delta = getPositionDifference(.{
                .tile_x = tile_x,
                .tile_y = tile_y,
            }, camera_position);

            const color = getTileColor(tile);

            drawRectangleInMeters(
                buffer,
                delta.x - tile_size / 2,
                delta.y - tile_size / 2,
                delta.x + tile_size / 2,
                delta.y + tile_size / 2,
                color.r,
                color.g,
                color.b,
            );
        }
    }
}

fn clearBackground(buffer: *api.OffScreenBuffer) void {
    drawRectangleInPixels(buffer, 0.0, 0.0, @floatFromInt(buffer.width), @floatFromInt(buffer.height), 0.5, 0.5, 0.5);
}

pub export fn getSoundSamples(memory: *api.Memory, buffer: *api.SoundOutputBuffer) callconv(.c) void {
    const state = getState(memory);
    const volume: i16 = 250;
    const sample_rate: f32 = @floatFromInt(buffer.samples_per_second);
    const phase_step: f32 = 2.0 * std.math.pi * state.tone_hz / sample_rate;

    for (0..buffer.samples_count) |i| {
        const index: f32 = @floatFromInt(state.running_sample_index);
        buffer.samples[i] = @intFromFloat(@sin(index * phase_step) * volume);
        state.running_sample_index +%= 1;
    }
}

/// 绘制相对于摄像机的米制矩形，屏幕中心为原点，正 Y 向上。
fn drawRectangleInMeters(
    buffer: *api.OffScreenBuffer,
    min_x: f32,
    min_y: f32,
    max_x: f32,
    max_y: f32,
    r: f32,
    g: f32,
    b: f32,
) void {
    const center_x = @as(f32, @floatFromInt(buffer.width)) * 0.5;
    const center_y = @as(f32, @floatFromInt(buffer.height)) * 0.5;

    const pixel_min_x = center_x + min_x * pixels_per_meter;
    const pixel_max_x = center_x + max_x * pixels_per_meter;
    const pixel_min_y = center_y - max_y * pixels_per_meter;
    const pixel_max_y = center_y - min_y * pixels_per_meter;

    drawRectangleInPixels(buffer, pixel_min_x, pixel_min_y, pixel_max_x, pixel_max_y, r, g, b);
}

fn drawRectangle(buffer: *api.OffScreenBuffer, x: f32, y: f32, width: f32, height: f32, color: Color) void {
    drawRectangleInPixels(buffer, x, y, x + width, y + height, color.r, color.g, color.b);
}

fn drawRectangleInPixels(
    buffer: *api.OffScreenBuffer,
    min_x: f32,
    min_y: f32,
    max_x: f32,
    max_y: f32,
    r: f32,
    g: f32,
    b: f32,
) void {
    const width: i32 = @intCast(buffer.width);
    const height: i32 = @intCast(buffer.height);

    const left = std.math.clamp(roundToInt(min_x), 0, width);
    const top = std.math.clamp(roundToInt(min_y), 0, height);
    const right = std.math.clamp(roundToInt(max_x), 0, width);
    const bottom = std.math.clamp(roundToInt(max_y), 0, height);

    if (left >= right or top >= bottom) return;

    const red_int: u8 = @intCast(roundToInt(r * 255.0));
    const green_int: u8 = @intCast(roundToInt(g * 255.0));
    const blue_int: u8 = @intCast(roundToInt(b * 255.0));

    var y = top;
    while (y < bottom) : (y += 1) {
        var x = left;
        while (x < right) : (x += 1) {
            buffer.setPixel(@intCast(x), @intCast(y), red_int, green_int, blue_int, 255);
        }
    }
}

fn drawText(buffer: *api.OffScreenBuffer, text: []const u8, x: f32, y: f32, scale: f32, color: Color) void {
    var current_x = x;
    const advance_width = 6.0 * scale;
    for (text) |c| {
        const glyph = font.getGlyph(c);
        drawGlyph(buffer, glyph, current_x, y, scale, color);
        current_x += advance_width;
    }
}

fn drawGlyph(buffer: *api.OffScreenBuffer, glyph: font.Glyph, x: f32, y: f32, scale: f32, color: Color) void {
    for (glyph, 0..) |bits, row| {
        for (0..5) |col| {
            const bit_index: u3 = @intCast(4 - col);
            const mask: u8 = @as(u8, 1) << bit_index;
            if (bits & mask != 0) {
                const col_f32: f32 = @floatFromInt(col);
                const row_f32: f32 = @floatFromInt(row);
                const pixel_x = x + col_f32 * scale;
                const pixel_y = y + row_f32 * scale;
                drawRectangleInPixels(buffer, pixel_x, pixel_y, pixel_x + scale, pixel_y + scale, color.r, color.g, color.b);
            }
        }
    }
}

fn drawDebugHud(buffer: *api.OffScreenBuffer, state: *const GameState) void {
    const background = Color{
        .r = 0.055,
        .g = 0.066,
        .b = 0.09,
    };

    // const white = Color{
    //     .r = 0.93,
    //     .g = 0.95,
    //     .b = 1.0,
    // };

    const yellow = Color{
        .r = 1.0,
        .g = 0.8,
        .b = 0.27,
    };

    drawRectangle(buffer, 10, 10, 270, 50, background);
    drawRectangle(buffer, 10, 10, 3, 50, yellow);

    var text_buffer: [32]u8 = undefined;
    const speed_text = std.fmt.bufPrint(
        &text_buffer,
        "SPEED {d:.1} M/S",
        .{state.player_speed},
    ) catch unreachable;
    drawText(buffer, speed_text, 20.0, 23.0, 3.0, yellow);
}

fn roundToInt(value: f32) i32 {
    return @intFromFloat(@round(value));
}

comptime {
    if (!(player_size > 0.0 and player_size <= tile_size)) {
        @compileError("Four-corner collision requires 0 < player_size <= tile_size.");
    }

    const update: api.UpdateAndRenderFn = &updateAndRender;
    const sound: api.GetSoundSamplesFn = &getSoundSamples;

    _ = update;
    _ = sound;
}
