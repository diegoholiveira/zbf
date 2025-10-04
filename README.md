# ZBF - Zig Bloom Filter

A simple Bloom filter implementation in Zig.

 **Disclaimer**: This was coded to explore Zig. Don't use in production.

## Usage

```zig
const Bloom = @import("root.zig").Bloom;

var bf = try Bloom(u64, std.hash.Wyhash).init(allocator, 1024, 7);
defer bf.deinit();

bf.insert(42);
const exists = bf.maybeContains(42);  // true (or maybe false positive)
```

## Tests

```bash
zig build test
```
