.text
.globl main
main:
    lui   $s7, 0x003f
    ori   $s7, $s7, 0xf000

wait_release:
    lw    $t0, 0($s7)
    srl   $t1, $t0, 16
    andi  $t1, $t1, 1
    bne   $t1, $zero, wait_release
    sll   $zero, $zero, 0

wait_press:
    lw    $t0, 0($s7)
    srl   $t1, $t0, 16
    andi  $t1, $t1, 1
    beq   $t1, $zero, wait_press
    sll   $zero, $zero, 0
compute_start:
    andi  $s0, $t0, 0xffff
    addu  $a0, $s0, $zero
    jal   is_prime
    sll   $zero, $zero, 0
    addu  $s1, $v0, $zero
    addu  $s2, $zero, $zero
    beq   $s1, $zero, show_result
    sll   $zero, $zero, 0

    addu  $a0, $s0, $zero
    addiu $a1, $zero, 1
    jal   is_palindrome
    sll   $zero, $zero, 0
    beq   $v0, $zero, check_octal
    sll   $zero, $zero, 0
    addiu $s2, $zero, 8

check_octal:
    addu  $a0, $s0, $zero
    addiu $a1, $zero, 3
    jal   is_palindrome
    sll   $zero, $zero, 0
    beq   $v0, $zero, check_decimal
    sll   $zero, $zero, 0
    ori   $s2, $s2, 4

check_decimal:
    addu  $a0, $s0, $zero
    addu  $a1, $zero, $zero
    jal   is_palindrome
    sll   $zero, $zero, 0
    beq   $v0, $zero, check_hexadecimal
    sll   $zero, $zero, 0
    ori   $s2, $s2, 2

check_hexadecimal:
    addu  $a0, $s0, $zero
    addiu $a1, $zero, 4
    jal   is_palindrome
    sll   $zero, $zero, 0
    beq   $v0, $zero, show_result
    sll   $zero, $zero, 0
    ori   $s2, $s2, 1

show_result:
    sw    $s2, 4($s7)
wait_release_after:
    lw    $t0, 0($s7)
    srl   $t1, $t0, 16
    andi  $t1, $t1, 1
    bne   $t1, $zero, wait_release_after
    sll   $zero, $zero, 0
    j     wait_press
    sll   $zero, $zero, 0

is_prime:
    addu  $v0, $zero, $zero
    sltiu $t0, $a0, 2
    bne   $t0, $zero, prime_return
    sll   $zero, $zero, 0
    addiu $t0, $zero, 2
    beq   $a0, $t0, prime_yes
    sll   $zero, $zero, 0
    andi  $t0, $a0, 1
    beq   $t0, $zero, prime_return
    sll   $zero, $zero, 0
    addiu $t1, $zero, 3
    addiu $t2, $zero, 9

prime_loop:
    sltu  $t3, $a0, $t2
    bne   $t3, $zero, prime_yes
    sll   $zero, $zero, 0
    modu  $v0, $a0, $t1
    beq   $v0, $zero, prime_return
    sll   $zero, $zero, 0
    sll   $t4, $t1, 2
    addu  $t2, $t2, $t4
    addiu $t2, $t2, 4
    addiu $t1, $t1, 2
    j     prime_loop
    sll   $zero, $zero, 0

prime_yes:
    addiu $v0, $zero, 1
prime_return:
    jr    $ra
    sll   $zero, $zero, 0

# a1 is the digit width for bases 2, 8 and 16. Zero selects base 10.
is_palindrome:
    addu  $t0, $a0, $zero
    addu  $t1, $zero, $zero
    addu  $t2, $a0, $zero
    addiu $t5, $zero, 1
    beq   $a1, $zero, decimal_loop_setup
    sll   $zero, $zero, 0
    sllv  $t6, $t5, $a1
    addiu $t6, $t6, -1

power_loop:
    and   $t4, $t2, $t6
    srlv  $t3, $t2, $a1
    sllv  $t1, $t1, $a1
    or    $t1, $t1, $t4
    addu  $t2, $t3, $zero
    bne   $t2, $zero, power_loop
    sll   $zero, $zero, 0
    j     palindrome_compare
    sll   $zero, $zero, 0

decimal_loop_setup:
    addiu $t7, $zero, 10
decimal_loop:
    divu  $t3, $t2, $t7
    modu  $t4, $t2, $t7
    sll   $t5, $t1, 3
    sll   $t6, $t1, 1
    addu  $t1, $t5, $t6
    addu  $t1, $t1, $t4
    addu  $t2, $t3, $zero
    bne   $t2, $zero, decimal_loop
    sll   $zero, $zero, 0

palindrome_compare:
    xor   $t5, $t0, $t1
    sltiu $v0, $t5, 1
    jr    $ra
    sll   $zero, $zero, 0
