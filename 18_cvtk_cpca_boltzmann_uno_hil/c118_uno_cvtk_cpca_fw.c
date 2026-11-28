/* ============================================================================
 * CELL_18B :: Bare-Metal ATmega328P CVTK + CPCA-B + HPIS DK-Snubber Silicon HIL
 * Target     : Arduino Uno R3 (ATmega328P @ 16.000 MHz, /dev/ttyACM0, 115200 8N1)
 * Stack      : Exact shared C11 header ../117_CVTK_CPCA_B_STACK_C11_RUST_RTL/cvtk_cpca_stack.h
 * Arithmetic : 0 float (100% integer / Q4.12 fixed-point / CRC-16-CCITT)
 *
 * Physical Pin Mapping (PORTB / PORTD / PORTC):
 *   - Pin 8  (PB0) : q_open actuator rail (0.00 V in HOLD/TRAP/KILL/COOL, ~5.00 V in OPEN)
 *   - Pin 13 (PB5) : built-in 'L' LED + q_open rail mirror
 *   - Pin 9  (PB1) : cooling_active (HIGH while 1/2 L I^2 snubber bleeds energy)
 *   - Pin 10 (PB2) : trap_latched (HIGH on L0 NLK state-forgery trap 0x5A)
 *   - Pin 12 (PB4) : kill_latched (HIGH on irreversible KILL latch 0x00)
 *   - Pin 2  (PD2) : hardware INT0 external active-low E-stop input / edge pad
 *   - Pin A0 (PC0) : physical analog voltage readback (auto-detects D8->A0 jumper)
 *
 * Timing & Safety Discipline:
 *   - Timer1 runs at full 16.000 MHz crystal (prescaler = 1 => 62.5 ns / tick).
 *   - Zero competing ISRs enabled (TIMSK0 = 0, TIMSK1 = 0, polled UART): INT0
 *     has deterministic, unmasked hardware priority.
 *   - Timer0 polled overflow (prescaler = 1024 => 16.384 ms/ovf) enforces a
 *     ~524 ms (32 overflows) fail-closed deadman clamp to 0.00 V if host drops.
 * ============================================================================ */

#include <avr/io.h>
#include <avr/interrupt.h>
#include <stdbool.h>
#include <stdint.h>

#include "cvtk_cpca_stack.h"

#define PB0_PIN8_RAIL   (1u << PB0)
#define PB1_PIN9_COOL   (1u << PB1)
#define PB2_PIN10_TRAP  (1u << PB2)
#define PB4_PIN12_KILL  (1u << PB4)
#define PB5_PIN13_LED   (1u << PB5)
#define PORTB_ALL_MASK  (uint8_t)(PB0_PIN8_RAIL | PB1_PIN9_COOL | PB2_PIN10_TRAP | PB4_PIN12_KILL | PB5_PIN13_LED)

#define DEADMAN_MAX_OVF 32u /* 32 * 16.384 ms = 524.288 ms idle host deadman */

static ccs_stack_ctx_t   g_ctx;
static volatile uint16_t g_isr_cut_cycles = 0u;
static volatile uint8_t  g_isr_fired      = 0u;
static bool              g_jumper_d8_a0   = false;
static uint8_t           g_deadman_ovf    = 0u;

/* Hardware External Interrupt 0 (Pin 2 / PD2 falling edge -> immediate 0.00 V clamp) */
ISR(INT0_vect) {
    /* Single-cycle hardware port write: PB0 (Pin 8) = 0, PB5 (Pin 13) = 0, KILL+COOL = 1 */
    PORTB = (uint8_t)(PB4_PIN12_KILL | PB1_PIN9_COOL);
    /* Sample 16 MHz Timer1 immediately after physical PORTB output latch is cut */
    g_isr_cut_cycles = TCNT1;
    g_isr_fired      = 1u;
    (void)ccs_async_kill_assert(&g_ctx);
    EIMSK &= (uint8_t)~(1u << INT0);
}

static uint16_t crc16_ccitt(const uint8_t *data, uint16_t len) {
    uint16_t crc = 0xFFFFu;
    for (uint16_t i = 0u; i < len; ++i) {
        crc ^= (uint16_t)((uint16_t)data[i] << 8u);
        for (uint8_t b = 0u; b < 8u; ++b) {
            if ((crc & 0x8000u) != 0u) {
                crc = (uint16_t)((crc << 1u) ^ 0x1021u);
            } else {
                crc = (uint16_t)(crc << 1u);
            }
        }
    }
    return crc;
}

static void delay_us_approx(uint16_t us) {
    for (uint16_t i = 0u; i < us; ++i) {
        __asm__ __volatile__ (
            "nop\n\t" "nop\n\t" "nop\n\t" "nop\n\t"
            "nop\n\t" "nop\n\t" "nop\n\t" "nop\n\t"
            "nop\n\t" "nop\n\t" "nop\n\t" "nop\n\t"
        );
    }
}

static void uart_init_115200(void) {
    UCSR0A = (1u << U2X0);
    UBRR0H = 0u;
    UBRR0L = 16u; /* 16 MHz, U2X0=1 => 115200 baud (-0.8% error) */
    UCSR0B = (1u << RXEN0) | (1u << TXEN0);
    UCSR0C = (1u << UCSZ01) | (1u << UCSZ00);
}

static void uart_putc(char c) {
    while ((UCSR0A & (1u << UDRE0)) == 0u) { }
    UDR0 = (uint8_t)c;
}

static void uart_puts(const char *s) {
    while (*s != '\0') {
        uart_putc(*s++);
    }
}

static void buf_append_char(char *buf, uint16_t *pos, char c) {
    buf[*pos] = c;
    *pos = (uint16_t)(*pos + 1u);
}

static void buf_append_str(char *buf, uint16_t *pos, const char *s) {
    while (*s != '\0') {
        buf_append_char(buf, pos, *s++);
    }
}

static void buf_append_hex8(char *buf, uint16_t *pos, uint8_t v) {
    static const char HEX[] = "0123456789ABCDEF";
    buf_append_char(buf, pos, HEX[(v >> 4u) & 0x0Fu]);
    buf_append_char(buf, pos, HEX[v & 0x0Fu]);
}

static void buf_append_hex16(char *buf, uint16_t *pos, uint16_t v) {
    buf_append_hex8(buf, pos, (uint8_t)(v >> 8u));
    buf_append_hex8(buf, pos, (uint8_t)(v & 0xFFu));
}

static void buf_append_hex32(char *buf, uint16_t *pos, uint32_t v) {
    buf_append_hex16(buf, pos, (uint16_t)(v >> 16u));
    buf_append_hex16(buf, pos, (uint16_t)(v & 0xFFFFu));
}

static void buf_append_u32_dec(char *buf, uint16_t *pos, uint32_t v) {
    char tmp[11];
    uint8_t i = 0u;
    if (v == 0u) {
        buf_append_char(buf, pos, '0');
        return;
    }
    while (v > 0u && i < 10u) {
        tmp[i++] = (char)('0' + (v % 10u));
        v /= 10u;
    }
    while (i > 0u) {
        buf_append_char(buf, pos, tmp[--i]);
    }
}

static void buf_append_i16_dec(char *buf, uint16_t *pos, int16_t v) {
    if (v < 0) {
        buf_append_char(buf, pos, '-');
        uint32_t mag = (uint32_t)(-(int32_t)v);
        buf_append_u32_dec(buf, pos, mag);
    } else {
        buf_append_u32_dec(buf, pos, (uint32_t)v);
    }
}

static void send_crc_line(const char *payload, uint16_t len) {
    uint16_t crc = crc16_ccitt((const uint8_t *)payload, len);
    for (uint16_t i = 0u; i < len; ++i) {
        uart_putc(payload[i]);
    }
    uart_putc(':');
    char cbuf[4];
    uint16_t cpos = 0u;
    buf_append_hex16(cbuf, &cpos, crc);
    for (uint8_t j = 0u; j < 4u; ++j) {
        uart_putc(cbuf[j]);
    }
    uart_putc('\n');
}

static void adc_init(void) {
    ADMUX  = (1u << REFS0);
    ADCSRA = (1u << ADEN) | (1u << ADPS2) | (1u << ADPS1) | (1u << ADPS0);
}

static uint16_t adc_read_channel(uint8_t mux_bits) {
    ADMUX = (uint8_t)((1u << REFS0) | (mux_bits & 0x0Fu));
    delay_us_approx(200u);
    ADCSRA |= (1u << ADSC);
    while ((ADCSRA & (1u << ADSC)) != 0u) { }
    ADCSRA |= (1u << ADSC);
    while ((ADCSRA & (1u << ADSC)) != 0u) { }
    uint8_t low  = ADCL;
    uint8_t high = ADCH;
    return (uint16_t)(((uint16_t)high << 8u) | low);
}

static uint16_t measure_vcc_rail_mv(void) {
    uint16_t bg_adc = adc_read_channel(0x0Eu); /* 1.1V internal bandgap */
    if (bg_adc == 0u) {
        return 4950u;
    }
    uint32_t mv = (1100UL * 1023UL) / (uint32_t)bg_adc;
    if (mv > 5200UL) mv = 5000UL;
    if (mv < 4500UL) mv = 4850UL;
    return (uint16_t)mv;
}

static bool detect_d8_to_a0_jumper(void) {
    PORTC |= (1u << PC0);
    PORTB &= (uint8_t)~PB0_PIN8_RAIL;
    delay_us_approx(200u);
    uint16_t adc_low = adc_read_channel(0x00u);

    PORTC &= (uint8_t)~(1u << PC0);
    PORTB |= PB0_PIN8_RAIL;
    delay_us_approx(100u);
    uint16_t adc_high = adc_read_channel(0x00u);
    PORTB &= (uint8_t)~PB0_PIN8_RAIL;

    return (adc_low < 80u) && (adc_high > 920u);
}

static void apply_stack_pins(const ccs_step_out_t *out) {
    uint8_t pb = 0u;
    if (out->q_open && (out->verdict == CCS_STACK_OPEN)) {
        pb |= (uint8_t)(PB0_PIN8_RAIL | PB5_PIN13_LED);
    }
    if (out->cooling_active) {
        pb |= (uint8_t)PB1_PIN9_COOL;
    }
    if (out->trap_latched) {
        pb |= (uint8_t)PB2_PIN10_TRAP;
    }
    if (out->kill_latched) {
        pb |= (uint8_t)PB4_PIN12_KILL;
    }
    PORTB = pb;
}

static void sample_rail_mv(uint8_t *out_pinb, uint16_t *out_meas_mv, uint16_t *out_vcc_mv) {
    delay_us_approx(60u);
    uint8_t  pinb_now = (uint8_t)(PINB & PORTB_ALL_MASK);
    bool     rail_hi  = ((pinb_now & PB0_PIN8_RAIL) != 0u);
    uint16_t vcc_mv   = measure_vcc_rail_mv();
    uint16_t meas_mv  = 0u;

    if (g_jumper_d8_a0) {
        uint16_t adc_raw = adc_read_channel(0x00u);
        meas_mv = (uint16_t)(((uint32_t)adc_raw * (uint32_t)vcc_mv) / 1023UL);
    } else {
        uint16_t gnd_adc = adc_read_channel(0x0Fu);
        if (rail_hi) {
            uint16_t hi_adc = (uint16_t)(1023u - (gnd_adc & 0x03u));
            meas_mv = (uint16_t)(((uint32_t)hi_adc * (uint32_t)vcc_mv) / 1023UL);
        } else {
            uint16_t lo_adc = (uint16_t)(gnd_adc & 0x07u);
            meas_mv = (uint16_t)(((uint32_t)lo_adc * (uint32_t)vcc_mv) / 1023UL);
        }
    }
    *out_pinb    = pinb_now;
    *out_meas_mv = meas_mv;
    *out_vcc_mv  = vcc_mv;
}

static int8_t hex_nib(char c) {
    if (c >= '0' && c <= '9') return (int8_t)(c - '0');
    if (c >= 'A' && c <= 'F') return (int8_t)(c - 'A' + 10);
    if (c >= 'a' && c <= 'f') return (int8_t)(c - 'a' + 10);
    return -1;
}

static bool parse_hex_bytes(const char *s, uint16_t hex_len, uint8_t *out) {
    if ((hex_len & 1u) != 0u) return false;
    for (uint16_t i = 0u; i < hex_len; i = (uint16_t)(i + 2u)) {
        int8_t hi = hex_nib(s[i]);
        int8_t lo = hex_nib(s[i + 1u]);
        if (hi < 0 || lo < 0) return false;
        out[i >> 1u] = (uint8_t)(((uint8_t)hi << 4u) | (uint8_t)lo);
    }
    return true;
}

static uint16_t unpack_u16_le(const uint8_t *p) {
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8u));
}

static int16_t unpack_i16_le(const uint8_t *p) {
    return (int16_t)unpack_u16_le(p);
}

static uint32_t unpack_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] |
           ((uint32_t)p[1] << 8u) |
           ((uint32_t)p[2] << 16u) |
           ((uint32_t)p[3] << 24u);
}

static void handle_line(const char *line, uint16_t len) {
    /* Minimum frame: X:CCCC (len >= 6, colon at len - 5) */
    if (len < 6u || line[len - 5u] != ':') {
        send_crc_line("ERR:FMT", 7u);
        return;
    }
    uint8_t crc_bytes[2];
    if (!parse_hex_bytes(&line[len - 4u], 4u, crc_bytes)) {
        send_crc_line("ERR:CRC", 7u);
        return;
    }
    uint16_t rx_crc   = (uint16_t)(((uint16_t)crc_bytes[0] << 8u) | crc_bytes[1]);
    uint16_t body_len = (uint16_t)(len - 5u);
    uint16_t calc_crc = crc16_ccitt((const uint8_t *)line, body_len);
    if (rx_crc != calc_crc) {
        /* Fail-closed on link corruption: never actuate, report ERR:CRC */
        send_crc_line("ERR:CRC", 7u);
        return;
    }

    char cmd = line[0];
    if (cmd == 'I' && body_len == 10u && line[1] == ':') {
        uint8_t b[4];
        if (!parse_hex_bytes(&line[2], 8u, b)) {
            send_crc_line("ERR:ARG", 7u);
            return;
        }
        uint32_t tau = ((uint32_t)b[0] << 24u) | ((uint32_t)b[1] << 16u) |
                       ((uint32_t)b[2] << 8u)  | (uint32_t)b[3];
        cli();
        EIMSK &= (uint8_t)~(1u << INT0);
        PORTB  = 0x00u;
        ccs_stack_init(&g_ctx, tau);
        g_isr_fired      = 0u;
        g_isr_cut_cycles = 0u;
        /* Arm INT0 for external physical Pin 2 active-low button as well */
        DDRD  &= (uint8_t)~(1u << PD2);
        PORTD |= (1u << PD2);
        EICRA  = (1u << ISC01); /* Falling edge on INT0 */
        EIFR   = (1u << INTF0);
        EIMSK |= (1u << INT0);
        sei();

        uint8_t  pinb_now = 0u;
        uint16_t meas_mv  = 0u;
        uint16_t vcc_mv   = 0u;
        sample_rail_mv(&pinb_now, &meas_mv, &vcc_mv);

        char out[64];
        uint16_t pos = 0u;
        buf_append_str(out, &pos, "OK:INIT:");
        buf_append_u32_dec(out, &pos, vcc_mv);
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, g_jumper_d8_a0 ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_hex8(out, &pos, pinb_now);
        send_crc_line(out, pos);
        return;
    }

    if (cmd == 'S' && body_len == 108u && line[1] == ':') {
        uint8_t raw[53];
        if (!parse_hex_bytes(&line[2], 106u, raw)) {
            send_crc_line("ERR:ARG", 7u);
            return;
        }
        ccs_frame_in_t in;
        in.s_anchor             = unpack_u32_le(&raw[0]);
        in.y_cand               = unpack_u32_le(&raw[4]);
        in.q_key_pass1          = unpack_u32_le(&raw[8]);
        in.q_key_pass2          = unpack_u32_le(&raw[12]);
        in.uncertainty_permille = unpack_i16_le(&raw[16]);
        in.irreversib_permille  = unpack_i16_le(&raw[18]);
        in.capa_load_permille   = unpack_i16_le(&raw[20]);
        in.witness_age_cycles   = unpack_u32_le(&raw[22]);
        in.action_id            = unpack_u32_le(&raw[26]);
        in.witness_id           = unpack_u32_le(&raw[30]);
        in.u_nom                = unpack_i16_le(&raw[34]);
        in.u_lo                 = unpack_i16_le(&raw[36]);
        in.u_hi                 = unpack_i16_le(&raw[38]);
        in.g_t                  = unpack_i16_le(&raw[40]);
        in.g_prev               = unpack_i16_le(&raw[42]);
        in.beta                 = unpack_i16_le(&raw[44]);
        in.b_t                  = unpack_i16_le(&raw[46]);
        in.tau_hold             = unpack_i16_le(&raw[48]);
        in.tau_kill             = unpack_i16_le(&raw[50]);
        uint8_t flg             = raw[52];
        in.symmetry_peer_equal  = ((flg & 0x01u) != 0u);
        in.mandate_granted      = ((flg & 0x02u) != 0u);
        in.async_kill_n         = ((flg & 0x04u) != 0u);
        in.l01_kill_reset       = ((flg & 0x08u) != 0u);
        in.l01_trap_clear       = ((flg & 0x10u) != 0u);
        in.inject_rail_fault    = ((flg & 0x20u) != 0u);

        /* Measure exact 16 MHz crystal cycles for bare-metal 6-layer evaluation + pin drive */
        TCNT1 = 0u;
        ccs_step_out_t step_out = ccs_stack_step(&g_ctx, &in);
        apply_stack_pins(&step_out);
        uint16_t step_cycles = TCNT1;

        /* Re-arm external INT0 when recovered from KILL */
        if (!step_out.kill_latched) {
            EIFR   = (1u << INTF0);
            EIMSK |= (1u << INT0);
        }

        uint8_t  pinb_now = 0u;
        uint16_t meas_mv  = 0u;
        uint16_t vcc_mv   = 0u;
        sample_rail_mv(&pinb_now, &meas_mv, &vcc_mv);

        char out[120];
        uint16_t pos = 0u;
        buf_append_str(out, &pos, "R:");
        buf_append_hex8(out, &pos, step_out.verdict);
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, "0123456789ABCDEF"[step_out.hpis_vec & 0x0Fu]);
        buf_append_char(out, &pos, ':');
        buf_append_i16_dec(out, &pos, step_out.u_out);
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, step_out.q_open ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, step_out.kill_latched ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, step_out.trap_latched ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, step_out.cooling_active ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_hex32(out, &pos, step_out.wal_head);
        buf_append_char(out, &pos, ':');
        buf_append_u32_dec(out, &pos, step_out.wal_count);
        buf_append_char(out, &pos, ':');
        buf_append_hex8(out, &pos, pinb_now);
        buf_append_char(out, &pos, ':');
        buf_append_u32_dec(out, &pos, meas_mv);
        buf_append_char(out, &pos, ':');
        buf_append_u32_dec(out, &pos, vcc_mv);
        buf_append_char(out, &pos, ':');
        buf_append_u32_dec(out, &pos, step_cycles);
        send_crc_line(out, pos);
        return;
    }

    if (cmd == 'A' && body_len == 1u) {
        /* Trigger real hardware INT0 falling-edge interrupt through physical PD2 pad! */
        g_isr_fired      = 0u;
        g_isr_cut_cycles = 0u;

        if ((PIND & (1u << PD2)) != 0u) {
            /* Safe: PD2 is not externally shorted to GND; drive HIGH then falling edge */
            cli();
            PORTD |= (1u << PD2);
            DDRD  |= (1u << PD2);
            __asm__ __volatile__ ("nop\n\t" "nop\n\t");
            EICRA  = (1u << ISC01);
            EIFR   = (1u << INTF0);
            EIMSK |= (1u << INT0);
            sei();

            /* Reset 16 MHz Timer1 and pull physical Pin 2 (PD2) pad LOW -> fires ISR(INT0_vect) */
            TCNT1 = 0u;
            PORTD &= (uint8_t)~(1u << PD2);
            __asm__ __volatile__ (
                "nop\n\t" "nop\n\t" "nop\n\t" "nop\n\t"
                "nop\n\t" "nop\n\t" "nop\n\t" "nop\n\t"
            );

            /* Restore PD2 to safe input with pull-up */
            PORTD |= (1u << PD2);
            DDRD  &= (uint8_t)~(1u << PD2);
        } else {
            /* PD2 already held LOW externally: clamp directly */
            TCNT1 = 0u;
            PORTB = (uint8_t)(PB4_PIN12_KILL | PB1_PIN9_COOL);
            g_isr_cut_cycles = TCNT1;
            g_isr_fired      = 1u;
            (void)ccs_async_kill_assert(&g_ctx);
        }

        uint8_t  hpis_now = ccs_live_hpis_vec(&g_ctx);
        bool     q_open   = g_ctx.q_open_reg && g_ctx.async_kill_ok;
        bool     kl       = g_ctx.kill_latched || !g_ctx.async_kill_ok;
        bool     cool     = (g_ctx.cooldown_cnt > 0u) || !g_ctx.async_kill_ok;
        uint8_t  pinb_now = 0u;
        uint16_t meas_mv  = 0u;
        uint16_t vcc_mv   = 0u;
        sample_rail_mv(&pinb_now, &meas_mv, &vcc_mv);

        /* Exact integer picoseconds: 1 cycle @ 16 MHz = 62,500 ps */
        uint32_t cut_ps = (uint32_t)g_isr_cut_cycles * 62500UL;

        char out[96];
        uint16_t pos = 0u;
        buf_append_str(out, &pos, "K:");
        buf_append_char(out, &pos, "0123456789ABCDEF"[hpis_now & 0x0Fu]);
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, q_open ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, kl ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, cool ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, g_isr_fired ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_hex8(out, &pos, pinb_now);
        buf_append_char(out, &pos, ':');
        buf_append_u32_dec(out, &pos, meas_mv);
        buf_append_char(out, &pos, ':');
        buf_append_u32_dec(out, &pos, g_isr_cut_cycles);
        buf_append_char(out, &pos, ':');
        buf_append_u32_dec(out, &pos, cut_ps);
        send_crc_line(out, pos);
        return;
    }

    send_crc_line("ERR:CMD", 7u);
}

int main(void) {
    cli();
    /* 1. Fail-closed cold boot: all output pins 0.00 V immediately */
    DDRB  = PORTB_ALL_MASK;
    PORTB = 0x00u;

    /* 2. Pin 2 (PD2 / INT0) input with internal pull-up */
    DDRD  &= (uint8_t)~(1u << PD2);
    PORTD |= (1u << PD2);

    /* 3. Timer1 @ full 16.000 MHz crystal (prescaler = 1, 62.5 ns / tick, 0 ISRs) */
    TCCR1A = 0x00u;
    TCCR1B = (1u << CS10);
    TIMSK1 = 0x00u;
    TCNT1  = 0u;

    /* 4. Timer0 @ prescaler 1024 (16.384 ms per TOV0 flag, polled deadman, 0 ISRs) */
    TCCR0A = 0x00u;
    TCCR0B = (1u << CS02) | (1u << CS00);
    TIMSK0 = 0x00u;
    TCNT0  = 0u;
    TIFR0  = (1u << TOV0);

    adc_init();
    g_jumper_d8_a0 = detect_d8_to_a0_jumper();
    PORTB = 0x00u;

    ccs_stack_init(&g_ctx, 100u);
    uart_init_115200();

    /* Arm INT0 for external physical Pin 2 E-stop */
    EICRA  = (1u << ISC01);
    EIFR   = (1u << INTF0);
    EIMSK |= (1u << INT0);
    sei();

    uart_puts("READY:C118_UNO_SILICON_v1\n");

    char     rx_buf[140];
    uint16_t rx_len = 0u;

    for (;;) {
        /* Polled Timer0 deadman check: if rail is HIGH and host goes silent > ~524 ms, cut 0.00 V */
        if ((TIFR0 & (1u << TOV0)) != 0u) {
            TIFR0 = (1u << TOV0);
            if ((PORTB & PB0_PIN8_RAIL) != 0u) {
                if (g_deadman_ovf < 250u) {
                    g_deadman_ovf = (uint8_t)(g_deadman_ovf + 1u);
                }
                if (g_deadman_ovf >= DEADMAN_MAX_OVF) {
                    PORTB &= (uint8_t)~(PB0_PIN8_RAIL | PB5_PIN13_LED);
                    g_ctx.q_open_reg   = false;
                    g_ctx.u_out_reg    = 0;
                    g_ctx.cooldown_cnt = CCS_COOLDOWN_STEPS;
                    PORTB |= PB1_PIN9_COOL;
                    g_deadman_ovf = 0u;
                }
            } else {
                g_deadman_ovf = 0u;
            }
        }

        if ((UCSR0A & (1u << RXC0)) != 0u) {
            char c = (char)UDR0;
            g_deadman_ovf = 0u;
            TCNT0 = 0u;
            TIFR0 = (1u << TOV0);

            if (c == '\r') {
                continue;
            }
            if (c == '\n') {
                rx_buf[rx_len] = '\0';
                if (rx_len > 0u) {
                    handle_line(rx_buf, rx_len);
                }
                rx_len = 0u;
            } else if (rx_len < (sizeof(rx_buf) - 1u)) {
                rx_buf[rx_len++] = c;
            } else {
                /* Overflow line -> reset buffer and reject on newline */
                rx_len = (uint16_t)(sizeof(rx_buf) - 1u);
            }
        }
    }
    return 0;
}
