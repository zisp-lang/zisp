//! Character names across every code point.

const std = @import("std");
const testing = std.testing;
const character = @import("zisp").character;

const SURROGATE_FIRST = 0xD800;
const SURROGATE_LAST = 0xDFFF;

/// Unicode 15.1 names 149,813 code points. U+1F5CF is named PAGE, which
/// CLHS gives to form feed, so it goes by `U+1F5CF`. The seven control
/// characters CLHS names add to the count.
const NAMED_CODE_POINTS = 149_813 - 1 + 7;

test "name-char of the char-name of every character returns that character" {
    var buf: [character.NAME_BUFFER]u8 = undefined;
    var named: usize = 0;
    var code: u21 = 0;
    while (code < character.CODE_LIMIT) : (code += 1) {
        if (code >= SURROGATE_FIRST and code <= SURROGATE_LAST) continue;
        const name = character.charNameInto(code, &buf);
        if (!std.mem.startsWith(u8, name, "U+")) named += 1;
        try testing.expectEqual(@as(?u21, code), character.codeForName(name));
    }
    try testing.expectEqual(@as(usize, NAMED_CODE_POINTS), named);
}
