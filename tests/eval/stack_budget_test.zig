//! Where on the stack evaluation stops.

const std = @import("std");
const testing = std.testing;
const stack_budget = @import("zisp").eval.stack_budget;

test "the floor is below where evaluation runs, with the reserve left over" {
    var marker: u8 = 0;
    const here = @intFromPtr(&marker);

    const floor = stack_budget.floorFor(here);

    try testing.expect(floor < here);
    try testing.expect(here - floor > stack_budget.RESERVE_BYTES);
}

test "the test runner evaluates on a stack of the evaluation size" {
    var marker: u8 = 0;
    const here = @intFromPtr(&marker);

    try testing.expect(here - stack_budget.floorFor(here) > stack_budget.EVALUATION_STACK_BYTES / 2);
}
