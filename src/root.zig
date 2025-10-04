const std = @import("std");

const bits_per_byte = 8;

/// A simple Bloom filter implementation for fast set membership testing.
/// Supports insert and lookup with configurable false positive rate.
/// Never produces false negatives.
///
/// T: the type of elements to store (e.g., u64, []const u8)
/// Hasher: hash algorithm to use (e.g., std.hash.Wyhash)
///
/// Example:
///   var bf = try Bloom(u64, std.hash.Wyhash).init(allocator, 1024, 7);
///   defer bf.deinit();
///   bf.insert(42);
///   const exists = bf.maybeContains(42); // true
pub fn Bloom(comptime T: type, comptime Hasher: type) type {
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        mutex: std.Thread.RwLock,
        bits: []u8,
        m_bits: usize, // total bits
        k: u8, // number of hash functions

        /// Creates a new Bloom filter.
        /// m_bits: total number of bits in the filter (more bits = lower false positive rate)
        /// k: number of hash functions (typical values: 3-10)
        /// Returns error if allocation fails.
        pub fn init(allocator: std.mem.Allocator, m_bits: usize, k: u8) !Self {
            const bytes = (m_bits + bits_per_byte - 1) / bits_per_byte;
            const buf = try allocator.alloc(u8, bytes);
            @memset(buf, 0);
            return .{
                .allocator = allocator,
                .mutex = .{},
                .bits = buf,
                .m_bits = m_bits,
                .k = k,
            };
        }

        /// Frees all memory used by the Bloom filter.
        /// Must be called when done to avoid memory leaks.
        pub fn deinit(self: *Self) void {
            self.allocator.free(self.bits);
            self.* = undefined;
        }

        inline fn setBit(self: *Self, idx: usize) void {
            // which byte contains this bit
            const byte_i = idx / 8;
            // bit position within that byte
            const bit: u3 = @intCast(idx % 8);
            // set the bit using OR
            self.bits[byte_i] |= @as(u8, 1) << bit;
        }

        inline fn getBit(self: *const Self, idx: usize) bool {
            // which byte contains this bit
            const byte_i = idx / 8;
            // bit position within that byte
            const bit: u3 = @intCast(idx % 8);
            // check if bit is 1
            return (self.bits[byte_i] >> bit) & 1 == 1;
        }

        /// Generates k hash indices for value x using double hashing.
        /// Instead of k separate hash functions, computes 2 and combines them:
        /// hash_i = (h1 + i*h2) % m_bits
        fn indices(self: *const Self, x: T, idx_buf: []usize) void {
            var h = Hasher.init(0);
            h.update(std.mem.asBytes(&x));
            const h1 = h.final();

            var h2h = Hasher.init(1);
            h2h.update(std.mem.asBytes(&x));
            const h2 = h2h.final() | 1; // forced odd for better distribution

            var i: usize = 0;
            while (i < idx_buf.len) : (i += 1) {
                const idx = @mod(h1 +% (i *% h2), self.m_bits);
                idx_buf[i] = idx;
            }
        }

        /// Adds an item to the Bloom filter.
        /// After insertion, maybeContains(x) will return true for this item.
        pub fn insert(self: *Self, x: T) void {
            self.mutex.lock();
            defer self.mutex.unlock();

            var indexes: [32]usize = undefined;
            const k: usize = @intCast(self.k);
            self.indices(x, indexes[0..k]);
            for (indexes[0..k]) |i| self.setBit(i);
        }

        /// Checks if an item might be in the filter.
        /// Returns false: item was definitely NOT inserted
        /// Returns true: item was probably inserted (may have false positives)
        pub fn maybeContains(self: *Self, x: T) bool {
            self.mutex.lockShared();
            defer self.mutex.unlockShared();

            var indexes: [32]usize = undefined;
            const k: usize = @intCast(self.k);
            self.indices(x, indexes[0..k]);
            for (indexes[0..k]) |i| {
                if (!self.getBit(i)) return false; // definite no
            }
            return true; // maybe
        }
    };
}

test "bloom basic" {
    const allocator = std.testing.allocator;
    var bf = try Bloom(u64, std.hash.Wyhash).init(allocator, 1 << 18, 7); // 256 KiBits (≈32 KiB)
    defer bf.deinit();

    const x: u64 = 42;
    try std.testing.expect(!bf.maybeContains(x));
    bf.insert(x);
    try std.testing.expect(bf.maybeContains(x));
}

test "bloom with many strings" {
    const allocator = std.testing.allocator;
    var bf = try Bloom([]const u8, std.hash.Wyhash).init(allocator, 1 << 20, 7); // 1 MiBit (~128 KiB)
    defer bf.deinit();

    const inserted = [_][]const u8{
        "apple",     "banana",     "cherry",    "date",   "elderberry",
        "fig",       "grape",      "honeydew",  "kiwi",   "lemon",
        "mango",     "nectarine",  "orange",    "papaya", "quince",
        "raspberry", "strawberry", "tangerine", "ugli",   "watermelon",
    };

    for (inserted) |w| bf.insert(w);

    for (inserted) |w| {
        try std.testing.expect(bf.maybeContains(w));
    }

    const others = [_][]const u8{
        "zucchini", "pear",      "plum",      "blackberry", "tomato",
        "avocado",  "blueberry", "cranberry", "grapefruit", "melon",
    };

    var falsePositives: usize = 0;
    for (others) |w| {
        if (bf.maybeContains(w)) falsePositives += 1;
    }

    std.debug.print("False positives: {d} of {d}\n", .{ falsePositives, others.len });
}
