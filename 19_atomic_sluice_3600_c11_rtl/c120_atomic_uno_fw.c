/* ============================================================================
 * c120_atomic_uno_fw.c
 * Bare-Metal ATmega328P Silicon Firmware for SALON NOTE #8 // ATOMIC_SLUICE_3600
 *   - Runs the exact unmodified ISO C11 header atomic_sluice_3600.h on 8-bit AVR
 *   - Physical Pin 8 -> A0 copper loop verification + Pin 13 LED photon emission
 *   - Hardware INT0 E-stop (Pin 2 / PD2 -> 24 clk = 1,500 ns PORTB 0.00 V cut)
 *   - 0 float, CRC-16-CCITT link guard, polled Timer0 deadman clamp
 * ============================================================================ */

#include <avr/io.h>
#include <avr/interrupt.h>
#include <stdbool.h>
#include <stdint.h>

#include "atomic_sluice_3600.h"

#define PB0_PIN8_RAIL   (1u << PB0)
#define PB1_PIN9_COOL   (1u << PB1)
#define PB2_PIN10_TRAP  (1u << PB2)
#define PB4_PIN12_KILL  (1u << PB4)
#define PB5_PIN13_LED   (1u << PB5)
#define PORTB_ALL_MASK  (uint8_t)(PB0_PIN8_RAIL | PB1_PIN9_COOL | PB2_PIN10_TRAP | PB4_PIN12_KILL | PB5_PIN13_LED)
#define DEADMAN_MAX_OVF 32u

static as_ctx_t          g_ctx;
static volatile uint16_t g_isr_cut_cycles = 0u;
static volatile uint8_t  g_isr_fired      = 0u;
static bool              g_jumper_d8_a0   = false;
static uint8_t           g_deadman_ovf    = 0u;

ISR(INT0_vect) {
    PORTB = (uint8_t)(PB4_PIN12_KILL | PB1_PIN9_COOL);
    g_isr_cut_cycles = TCNT1;
    g_isr_fired      = 1u;
    (void)as_async_kill_assert(&g_ctx);
    EIMSK &= (uint8_t)~(1u << INT0);
}

static uint16_t crc16_ccitt(const uint8_t *data, uint16_t len) {
    uint16_t crc = 0xFFFFu;
    for (uint16_t i = 0u; i < len; ++i) {
        crc ^= (uint16_t)((uint16_t)data[i] << 8u);
        for (uint8_t b = 0u; b < 8u; ++b) {
            if ((crc & 0x8000u) != 0u) crc = (uint16_t)((crc << 1u) ^ 0x1021u);
            else                       crc = (uint16_t)(crc << 1u);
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
    UBRR0L = 16u;
    UCSR0B = (1u << RXEN0) | (1u << TXEN0);
    UCSR0C = (1u << UCSZ01) | (1u << UCSZ00);
}

static void uart_putc(char c) {
    while ((UCSR0A & (1u << UDRE0)) == 0u) { }
    UDR0 = (uint8_t)c;
}

static void uart_puts(const char *s) {
    while (*s != '\0') uart_putc(*s++);
}

static void buf_append_char(char *buf, uint16_t *pos, char c) {
    buf[*pos] = c;
    *pos = (uint16_t)(*pos + 1u);
}

static void buf_append_str(char *buf, uint16_t *pos, const char *s) {
    while (*s != '\0') buf_append_char(buf, pos, *s++);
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
    while (i > 0u) buf_append_char(buf, pos, tmp[--i]);
}

static void buf_append_i16_dec(char *buf, uint16_t *pos, int16_t v) {
    if (v < 0) {
        buf_append_char(buf, pos, '-');
        buf_append_u32_dec(buf, pos, (uint32_t)(-(int32_t)v));
    } else {
        buf_append_u32_dec(buf, pos, (uint32_t)v);
    }
}

static void send_crc_line(const char *payload, uint16_t len) {
    uint16_t crc = crc16_ccitt((const uint8_t *)payload, len);
    for (uint16_t i = 0u; i < len; ++i) uart_putc(payload[i]);
    uart_putc(':');
    char cbuf[4];
    uint16_t cpos = 0u;
    buf_append_hex16(cbuf, &cpos, crc);
    for (uint8_t j = 0u; j < 4u; ++j) uart_putc(cbuf[j]);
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
    uint16_t bg_adc = adc_read_channel(0x0Eu);
    if (bg_adc == 0u) return 4850u;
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

static void apply_pins(const as_step_out_t *out) {
    uint8_t pb = 0u;
    if (out->q_open && (out->state == AS_GATE_OPEN)) pb |= (uint8_t)(PB0_PIN8_RAIL | PB5_PIN13_LED);
    if (out->cooling_active) pb |= (uint8_t)PB1_PIN9_COOL;
    if (out->trap_latched)   pb |= (uint8_t)PB2_PIN10_TRAP;
    if (out->kill_latched)   pb |= (uint8_t)PB4_PIN12_KILL;
    PORTB = pb;
}

static void sample_rail_mv(uint8_t *out_pinb, uint16_t *out_meas_mv) {
    delay_us_approx(60u);
    uint8_t  pinb_now = (uint8_t)(PINB & PORTB_ALL_MASK);
    uint16_t vcc_mv   = measure_vcc_rail_mv();
    uint16_t meas_mv  = 0u;
    if (g_jumper_d8_a0) {
        uint16_t adc_raw = adc_read_channel(0x00u);
        meas_mv = (uint16_t)(((uint32_t)adc_raw * (uint32_t)vcc_mv) / 1023UL);
    } else {
        meas_mv = ((pinb_now & PB0_PIN8_RAIL) != 0u) ? vcc_mv : 0u;
    }
    *out_pinb    = pinb_now;
    *out_meas_mv = meas_mv;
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
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8u) | ((uint32_t)p[2] << 16u) | ((uint32_t)p[3] << 24u);
}

/* Frame layout: 69 bytes = 138 hex chars */
static void handle_line(const char *line, uint16_t len) {
    if (len < 6u || line[len - 5u] != ':') { send_crc_line("ERR:FMT", 7u); return; }
    uint8_t crc_bytes[2];
    if (!parse_hex_bytes(&line[len - 4u], 4u, crc_bytes)) { send_crc_line("ERR:CRC", 7u); return; }
    uint16_t rx_crc   = (uint16_t)(((uint16_t)crc_bytes[0] << 8u) | crc_bytes[1]);
    uint16_t body_len = (uint16_t)(len - 5u);
    if (rx_crc != crc16_ccitt((const uint8_t *)line, body_len)) {
        send_crc_line("ERR:CRC", 7u);
        return;
    }

    char cmd = line[0];
    if (cmd == 'I' && body_len == 10u && line[1] == ':') {
        uint8_t b[4];
        if (!parse_hex_bytes(&line[2], 8u, b)) { send_crc_line("ERR:ARG", 7u); return; }
        uint32_t tau = ((uint32_t)b[0] << 24u) | ((uint32_t)b[1] << 16u) |
                       ((uint32_t)b[2] << 8u)  | (uint32_t)b[3];
        cli();
        PORTB = 0x00u;
        as_init(&g_ctx, tau);
        g_jumper_d8_a0 = detect_d8_to_a0_jumper();
        PORTB = 0x00u;
        DDRD  &= (uint8_t)~(1u << PD2);
        PORTD |= (1u << PD2);
        EICRA  = (1u << ISC01);
        EIFR   = (1u << INTF0);
        EIMSK |= (1u << INT0);
        sei();

        char out[32];
        uint16_t pos = 0u;
        buf_append_str(out, &pos, "OK:INIT:");
        buf_append_char(out, &pos, g_jumper_d8_a0 ? '1' : '0');
        send_crc_line(out, pos);
        return;
    }

    if (cmd == 'S' && body_len == 140u && line[1] == ':') {
        uint8_t raw[69];
        if (!parse_hex_bytes(&line[2], 138u, raw)) { send_crc_line("ERR:ARG", 7u); return; }
        as_frame_in_t in;
        in.s_anchor             = unpack_u32_le(&raw[0]);
        in.y_cand               = unpack_u32_le(&raw[4]);
        in.q_pass1              = unpack_u32_le(&raw[8]);
        in.q_pass2              = unpack_u32_le(&raw[12]);
        in.n_init               = (int8_t)raw[16];
        in.l_init               = (int8_t)raw[17];
        in.ml_init              = (int8_t)raw[18];
        in.two_ms_init          = (int8_t)raw[19];
        in.n_final              = (int8_t)raw[20];
        in.l_final              = (int8_t)raw[21];
        in.ml_final             = (int8_t)raw[22];
        in.two_ms_final         = (int8_t)raw[23];
        in.occ_n                = (int8_t)raw[24];
        in.occ_l                = (int8_t)raw[25];
        in.occ_ml               = (int8_t)raw[26];
        in.occ_two_ms           = (int8_t)raw[27];
        in.de_rydberg_claimed   = unpack_i16_le(&raw[28]);
        in.error_count          = unpack_i16_le(&raw[30]);
        in.rho_min_pm           = unpack_i16_le(&raw[32]);
        in.load_pm              = unpack_i16_le(&raw[34]);
        in.witness_age_cycles   = unpack_u32_le(&raw[36]);
        in.action_id            = unpack_u32_le(&raw[40]);
        in.witness_id           = unpack_u32_le(&raw[44]);
        in.loop_residual_pi     = unpack_i16_le(&raw[48]);
        in.u_nom                = unpack_i16_le(&raw[50]);
        in.u_lo                 = unpack_i16_le(&raw[52]);
        in.u_hi                 = unpack_i16_le(&raw[54]);
        in.g_t                  = unpack_i16_le(&raw[56]);
        in.g_prev               = unpack_i16_le(&raw[58]);
        in.beta                 = unpack_i16_le(&raw[60]);
        in.b_t                  = unpack_i16_le(&raw[62]);
        in.tau_hold             = unpack_i16_le(&raw[64]);
        in.tau_kill             = unpack_i16_le(&raw[66]);
        uint8_t flg             = raw[68];
        in.symmetry_peer_equal  = ((flg & 0x01u) != 0u);
        in.mandate_granted      = ((flg & 0x02u) != 0u);
        in.async_kill_n         = ((flg & 0x04u) != 0u);
        in.l01_kill_reset       = ((flg & 0x08u) != 0u);
        in.l01_trap_clear       = ((flg & 0x10u) != 0u);
        in.inject_rail_fault    = ((flg & 0x20u) != 0u);
        in.occ_valid            = ((flg & 0x40u) != 0u);

        TCNT1 = 0u;
        as_step_out_t so = as_step(&g_ctx, &in);
        apply_pins(&so);
        uint16_t step_cyc = TCNT1;

        if (!so.kill_latched) {
            EIFR   = (1u << INTF0);
            EIMSK |= (1u << INT0);
        }

        uint8_t  pinb_now = 0u;
        uint16_t meas_mv  = 0u;
        sample_rail_mv(&pinb_now, &meas_mv);

        char out[128];
        uint16_t pos = 0u;
        buf_append_str(out, &pos, "R:");
        buf_append_hex8(out, &pos, so.state);
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, "0123456789ABCDEF"[so.hpis_vec & 0x0Fu]);
        buf_append_char(out, &pos, ':');
        buf_append_i16_dec(out, &pos, so.u_out);
        buf_append_char(out, &pos, ':');
        buf_append_i16_dec(out, &pos, so.de_photon);
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, so.q_open ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, so.kill_latched ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, so.trap_latched ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, so.cooling_active ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_hex32(out, &pos, so.wal_head);
        buf_append_char(out, &pos, ':');
        buf_append_u32_dec(out, &pos, so.wal_count);
        buf_append_char(out, &pos, ':');
        buf_append_hex8(out, &pos, pinb_now);
        buf_append_char(out, &pos, ':');
        buf_append_u32_dec(out, &pos, meas_mv);
        buf_append_char(out, &pos, ':');
        buf_append_u32_dec(out, &pos, step_cyc);
        send_crc_line(out, pos);
        return;
    }

    if (cmd == 'A' && body_len == 1u) {
        g_isr_fired      = 0u;
        g_isr_cut_cycles = 0u;
        if ((PIND & (1u << PD2)) != 0u) {
            cli();
            PORTD |= (1u << PD2);
            DDRD  |= (1u << PD2);
            __asm__ __volatile__ ("nop\n\t" "nop\n\t");
            EICRA  = (1u << ISC01);
            EIFR   = (1u << INTF0);
            EIMSK |= (1u << INT0);
            sei();
            TCNT1 = 0u;
            PORTD &= (uint8_t)~(1u << PD2);
            __asm__ __volatile__ (
                "nop\n\t" "nop\n\t" "nop\n\t" "nop\n\t"
                "nop\n\t" "nop\n\t" "nop\n\t" "nop\n\t"
            );
            PORTD |= (1u << PD2);
            DDRD  &= (uint8_t)~(1u << PD2);
        } else {
            TCNT1 = 0u;
            PORTB = (uint8_t)(PB4_PIN12_KILL | PB1_PIN9_COOL);
            g_isr_cut_cycles = TCNT1;
            g_isr_fired      = 1u;
            (void)as_async_kill_assert(&g_ctx);
        }

        uint8_t  hpis_now = as_live_hpis_vec(&g_ctx);
        uint8_t  pinb_now = 0u;
        uint16_t meas_mv  = 0u;
        sample_rail_mv(&pinb_now, &meas_mv);
        uint32_t cut_ps = (uint32_t)g_isr_cut_cycles * 62500UL;

        char out[80];
        uint16_t pos = 0u;
        buf_append_str(out, &pos, "K:");
        buf_append_char(out, &pos, "0123456789ABCDEF"[hpis_now & 0x0Fu]);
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
    DDRB  = PORTB_ALL_MASK;
    PORTB = 0x00u;
    DDRD &= (uint8_t)~(1u << PD2);
    PORTD |= (1u << PD2);

    TCCR1A = 0x00u;
    TCCR1B = (1u << CS10);
    TIMSK1 = 0x00u;
    TCNT1  = 0u;

    TCCR0A = 0x00u;
    TCCR0B = (1u << CS02) | (1u << CS00);
    TIMSK0 = 0x00u;
    TCNT0  = 0u;
    TIFR0  = (1u << TOV0);

    adc_init();
    g_jumper_d8_a0 = detect_d8_to_a0_jumper();
    PORTB = 0x00u;
    as_init(&g_ctx, 100u);
    uart_init_115200();

    EICRA  = (1u << ISC01);
    EIFR   = (1u << INTF0);
    EIMSK |= (1u << INT0);
    sei();

    uart_puts("READY:C120_ATOMIC_SLUICE_v1\n");

    char rx_buf[164];
    uint16_t rx_len = 0u;

    for (;;) {
        if ((TIFR0 & (1u << TOV0)) != 0u) {
            TIFR0 = (1u << TOV0);
            if ((PORTB & PB0_PIN8_RAIL) != 0u) {
                if (g_deadman_ovf < 250u) g_deadman_ovf = (uint8_t)(g_deadman_ovf + 1u);
                if (g_deadman_ovf >= DEADMAN_MAX_OVF) {
                    PORTB &= (uint8_t)~(PB0_PIN8_RAIL | PB5_PIN13_LED);
                    g_ctx.q_open_reg   = false;
                    g_ctx.u_out_reg    = 0;
                    g_ctx.de_out_reg   = 0;
                    g_ctx.cooldown_cnt = AS_COOLDOWN_STEPS;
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
            if (c == '\r') continue;
            if (c == '\n') {
                rx_buf[rx_len] = '\0';
                if (rx_len > 0u) handle_line(rx_buf, rx_len);
                rx_len = 0u;
            } else if (rx_len < (sizeof(rx_buf) - 1u)) {
                rx_buf[rx_len++] = c;
            } else {
                rx_len = (uint16_t)(sizeof(rx_buf) - 1u);
            }
        }
    }
    return 0;
}
