# The first iteration warms the predicted path. An uncached load holds the
# older branch unresolved even when the instructions are all in the I-cache.
    lui   s0, 0x3f
    ori   s0, s0, 0xf000
    addiu t0, zero, 1
    sw    t0, 4(s0)
    addiu s1, s0, 0
    addiu s2, zero, 8
    addiu s3, zero, 0
loop:
    lw    t0, 0(s1)
    bne   t0, zero, outer_target
    addiu s3, s3, 1
    beq   zero, zero, inner_target
    addiu s3, s3, 8
    lw    t1, 32(s0)
    sw    s3, 36(s0)
inner_target:
    addiu s3, s3, 2
outer_target:
    addiu s2, s2, -1
    andi  t2, s2, 1
    sll   t2, t2, 2
    addu  s1, s0, t2
    bne   s2, zero, loop
    sll   zero, zero, 0
# The delay slot must perform its MMIO access exactly once, even when the
# branch retires before that slot can issue at the head of the ROB.
    beq   zero, zero, load_target
    lw    s3, 4(s0)
    addiu s3, s3, 7
    sw    s3, 36(s0)
load_target:
    beq   zero, zero, store_target
    sw    s3, 8(s0)
    lw    t1, 32(s0)
    addiu s3, s3, 7
store_target:
    lw    s4, 8(s0)
    addu  s3, s3, s4
    sw    s3, 12(s0)
# A wrong-path direct jump can steer the IFU toward a device register.
# The device page must never receive instruction refill requests.
    addiu t3, zero, 4
    j     device_slot
    sll   zero, zero, 0
probe_device:
    lw    t0, 4(s0)
    bne   t0, zero, skip_device
    addiu s3, s3, 1
    j     0x3ff040
device_slot:
    sll   zero, zero, 0
skip_device:
    addiu t3, t3, -1
    bne   t3, zero, probe_device
    sll   zero, zero, 0
    sw    s3, 16(s0)
