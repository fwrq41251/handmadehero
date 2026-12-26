const std = @import("std");

const arena = @import("arena.zig");

pub const chunk_size = 16;
pub const chunk_columns = 24;
pub const chunk_rows = 24;
pub const chunk_layers = 2;

pub const Tile = enum(u8) {
    floor = 0,
    wall = 1,
    stair_up = 2,
    stair_down = 3,

    pub fn isWalkable(self: Tile) bool {
        return switch (self) {
            .floor, .stair_up, .stair_down => true,
            .wall => false,
        };
    }
};

pub const TileChunk = struct {
    tiles: ?*[chunk_size][chunk_size]Tile = null,
};

pub const World = struct {
    arena: arena.Arena,
    chunks: []TileChunk,
    chunk_width: usize,
    chunk_height: usize,
    chunk_depth: usize,

    pub fn init(memory: []u8) World {
        var arena_obj = arena.Arena.init(memory);

        const chunk_count = chunk_columns * chunk_rows * chunk_layers;
        const chunks = arena_obj.pushArray(TileChunk, chunk_count);
        for (chunks) |*chunk| {
            chunk.* = .{};
        }

        var world = World{
            .arena = arena_obj,
            .chunks = chunks,
            .chunk_width = chunk_columns,
            .chunk_height = chunk_rows,
            .chunk_depth = chunk_layers,
        };
        world.loadMaps();
        return world;
    }

    fn loadMaps(self: *World) void {
        self.generateRoom(0, 0, 0);
        self.setTile(8, 4, 0, Tile.stair_up);
        generateRoomForLayer(self, 0);
        self.generateRoom(0, 0, 1);
        self.setTile(8, 4, 1, Tile.stair_down);
        generateRoomForLayer(self, 1);
    }

    fn generateRoomForLayer(self: *World, z: i32) void {
        var prng = std.Random.DefaultPrng.init(12345);
        const random = prng.random();
        var x: i32 = 0;
        var y: i32 = 0;
        for (1..chunk_columns) |_| {
            const go_right = random.boolean();
            if (go_right) {
                x += tile_map_width;
            } else {
                y += tile_map_height;
            }
            self.generateRoom(x, y, z);
            self.connectRooms(x, y, z, go_right);
        }
    }

    fn generateRoom(self: *World, x: i32, y: i32, z: i32) void {
        for (0..tile_map_height) |local_y| {
            for (0..tile_map_width) |local_x| {
                const is_wall =
                    local_x == 0 or local_x == tile_map_width - 1 or
                    local_y == 0 or local_y == tile_map_height - 1;

                const tile_x = x + @as(i32, @intCast(local_x));
                const tile_y = y + @as(i32, @intCast(local_y));

                self.setTile(tile_x, tile_y, z, if (is_wall) Tile.wall else Tile.floor);
            }
        }
    }

    fn getTileChunk(
        self: *const World,
        x: i32,
        y: i32,
        z: i32,
    ) ?*TileChunk {
        if (x < 0 or y < 0 or z < 0) return null;
        const usize_x: usize = @intCast(x);
        const usize_y: usize = @intCast(y);
        const usize_z: usize = @intCast(z);
        const out_of_world = usize_x >= self.chunk_width or usize_y >= self.chunk_height or usize_z >= self.chunk_depth;
        if (out_of_world) return null;
        const index = usize_z * self.chunk_height * self.chunk_width + usize_y * self.chunk_width + usize_x;
        return &self.chunks[index];
    }

    pub fn getTile(self: *const World, tile_x: i32, tile_y: i32, layer_z: i32) Tile {
        const p = getChunkPosition(tile_x, tile_y);
        const chunk = self.getTileChunk(p.chunk_x, p.chunk_y, layer_z) orelse return Tile.wall;
        const tiles = chunk.tiles orelse return Tile.wall;
        return tiles[p.local_y][p.local_x];
    }

    pub fn setTile(self: *World, tile_x: i32, tile_y: i32, layer_z: i32, value: Tile) void {
        const p = getChunkPosition(tile_x, tile_y);
        const chunk = self.getTileChunk(p.chunk_x, p.chunk_y, layer_z) orelse return;
        if (chunk.tiles == null) {
            chunk.tiles = self.arena.pushStruct([chunk_size][chunk_size]Tile);
            chunk.tiles.?.* = .{.{Tile.wall} ** chunk_size} ** chunk_size;
        }
        chunk.tiles.?[p.local_y][p.local_x] = value;
    }

    fn connectRooms(self: *World, x: i32, y: i32, z: i32, go_right: bool) void {
        if (go_right) {
            self.setTile(x - 1, y + 3, z, Tile.floor);
            self.setTile(x, y + 3, z, Tile.floor);
        } else {
            self.setTile(x + 8, y - 1, z, Tile.floor);
            self.setTile(x + 8, y, z, Tile.floor);
        }
    }
};

const tile_map_width = 16;
const tile_map_height = 9;

const ChunkPosition = struct {
    chunk_x: i32,
    chunk_y: i32,
    local_x: usize,
    local_y: usize,
};

fn getChunkPosition(tile_x: i32, tile_y: i32) ChunkPosition {
    return .{
        .chunk_x = @divFloor(tile_x, chunk_size),
        .chunk_y = @divFloor(tile_y, chunk_size),
        .local_x = @intCast(@mod(tile_x, chunk_size)),
        .local_y = @intCast(@mod(tile_y, chunk_size)),
    };
}
