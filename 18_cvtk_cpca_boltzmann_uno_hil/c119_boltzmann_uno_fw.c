/* ============================================================================
 * CELL_18C :: Bare-Metal ATmega328P Boltzmann Silicon Diode & Copper-Loop Sluice
 * Target     : Arduino Uno R3 (ATmega328P @ 16.000 MHz, /dev/ttyACM0, 115200 8N1)
 * Arithmetic : 0 float — Exact SI-2019 Defining Integers on 8-Bit Silicon:
 *                k_B = 1,380,649 * 10^-29 J/K   (exact SI-2019)
 *                e   = 1,602,176,634 * 10^-28 C (exact SI-2019)
 *                k_B * ln(2) = 9,569,930 pico-zJ / (mK * bit) (_sluice_core.py)
 *                V_T = (138,064,900,000 * T_mK) / 1,602,176,634 nanovolts (nV)
 *
 * Hardware Physics & AREF Settling Guard:
 *   - Official Uno R3 carries a 100 nF capacitor on AREF (Pin 21).
 *   - Switching ADMUX from AVcc (~4.85 V, Pin A0 copper loop) to the internal
 *     1.1 V bandgap (R_out ~ 32 kOhm, ADC8 silicon p-n temperature diode) has
 *     tau = R*C ~ 3.2 ms. We enforce a deterministic 20 ms discharge settle +
 *     2 dummy conversions + 64x oversampling (adc8_sum64) so AREF settles <0.2 LSB!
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

/* Exact SI-2019 defining integers (0 float) */
#define SI_KB_MANTISSA          1380649ULL      /* k_B = 1380649 * 10^-29 J/K */
#define SI_ELEM_CHARGE_MANTISSA 1602176634ULL   /* q   = 1602176634 * 10^-28 C */
#define SI_KB_LN2_PICO_ZJ_MK    9569930ULL      /* k_B*ln(2) in 10^-33 J/(mK*bit) */

/* Silicon operating envelope in millikelvin: [-40 C .. +85 C] = [233,150 .. 358,150] mK,
 * with soft HOLD warning margin at +70 C = 343,150 mK */
#define THERM_MIN_MK            233150UL
#define THERM_HOLD_WARN_MK      343150UL
#define THERM_MAX_KILL_MK       358150UL

/* Pruned bits per synchronous 6-layer evaluation at Pi_K -> Omega (64 candidate bits -> 2-bit gate) */
#define PRUNED_BITS_PER_STEP    62ULL

#define DEADMAN_MAX_OVF         64u /* ~1.048 s idle host deadman (accommodates 20 ms ADC8 settle) */

static ccs_stack_ctx_t   g_ctx;
static volatile uint16_t g_isr_cut_cycles  = 0u;
static volatile uint8_t  g_isr_fired       = 0u;
static bool              g_jumper_d8_a0    = false;
static uint8_t           g_deadman_ovf     = 0u;
static uint16_t          g_boot_adc8_sum64 = 0u;
static uint32_t          g_anchor_temp_mk  = 298150UL; /* Default 25.00 C ambient anchor */
static uint64_t          g_cum_landauer_zj_micro = 0ULL; /* Cumulative erased heat in 10^-27 J (rJ) */

ISR(INT0_vect) {
    PORTB = (uint8_t)(PB4_PIN12_KILL | PB1_PIN9_COOL);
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

static void delay_ms_exact(uint16_t ms) {
    for (uint16_t m = 0u; m < ms; ++m) {
        delay_us_approx(1000u);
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

static void buf_append_u64_dec(char *buf, uint16_t *pos, uint64_t v) {
    char tmp[22];
    uint8_t i = 0u;
    if (v == 0ULL) {
        buf_append_char(buf, pos, '0');
        return;
    }
    while (v > 0ULL && i < 21u) {
        tmp[i++] = (char)('0' + (uint8_t)(v % 10ULL));
        v /= 10ULL;
    }
    while (i > 0u) {
        buf_append_char(buf, pos, tmp[--i]);
    }
}

static void buf_append_i32_dec(char *buf, uint16_t *pos, int32_t v) {
    if (v < 0) {
        buf_append_char(buf, pos, '-');
        uint64_t mag = (uint64_t)(-(int64_t)v);
        buf_append_u64_dec(buf, pos, mag);
    } else {
        buf_append_u64_dec(buf, pos, (uint64_t)v);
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

static uint16_t adc_single_conv(void) {
    ADCSRA |= (1u << ADSC);
    while ((ADCSRA & (1u << ADSC)) != 0u) { }
    uint8_t low  = ADCL;
    uint8_t high = ADCH;
    return (uint16_t)(((uint16_t)high << 8u) | low);
}

/* Read channel against AVcc (~4.85 V). Includes 2 ms AREF recharge settle if coming from 1.1V. */
static uint16_t adc_read_avcc_channel(uint8_t mux_bits, bool settle_aref) {
    ADMUX = (uint8_t)((1u << REFS0) | (mux_bits & 0x0Fu));
    if (settle_aref) {
        delay_ms_exact(2u);
    } else {
        delay_us_approx(200u);
    }
    (void)adc_single_conv();
    return adc_single_conv();
}

/* Read internal ATmega328P silicon p-n diode temperature channel (ADC8, MUX=0b1000)
 * against internal 1.1V bandgap (REFS1=1, REFS0=1).
 * Waits 20 ms for Uno R3's 100 nF AREF capacitor to discharge from 4.85V -> 1.10V,
 * then sums 64 consecutive 10-bit conversions (range 0..65472, ~16.3 mK/count). */
static uint16_t adc_read_silicon_diode_sum64(void) {
    ADMUX = (uint8_t)((1u << REFS1) | (1u << REFS0) | 0x08u);
    delay_ms_exact(20u);
    (void)adc_single_conv();
    (void)adc_single_conv();
    uint16_t sum64 = 0u;
    for (uint8_t i = 0u; i < 64u; ++i) {
        sum64 = (uint16_t)(sum64 + adc_single_conv());
    }
    /* Restore AVcc reference immediately so A0 is ready */
    ADMUX = (1u << REFS0);
    delay_ms_exact(2u);
    (void)adc_single_conv();
    return sum64;
}

static uint16_t measure_vcc_rail_mv(void) {
    uint16_t bg_adc = adc_read_avcc_channel(0x0Eu, false);
    if (bg_adc == 0u) return 4850u;
    uint32_t mv = (1100UL * 1023UL) / (uint32_t)bg_adc;
    if (mv > 5200UL) mv = 5000UL;
    if (mv < 4400UL) mv = 4850UL;
    return (uint16_t)mv;
}

static bool detect_d8_to_a0_jumper(void) {
    PORTC |= (1u << PC0);
    PORTB &= (uint8_t)~PB0_PIN8_RAIL;
    uint16_t adc_low = adc_read_avcc_channel(0x00u, true);

    PORTC &= (uint8_t)~(1u << PC0);
    PORTB |= PB0_PIN8_RAIL;
    uint16_t adc_high = adc_read_avcc_channel(0x00u, false);
    PORTB &= (uint8_t)~PB0_PIN8_RAIL;

    return (adc_low < 80u) && (adc_high > 920u);
}

/* Convert 64x oversampled ADC8 diode sum into millikelvin:
 *   ATmega328P p-n diode slope: k ~ 1.0286 mV/K, 1 LSB @ 1.10V = 1.0742 mV
 *   => 1 LSB = 1.0443 K => 1 count of sum64 = 1044.3 / 64 = 16.318 mK ~ 1044 / 64 mK.
 *   Exact integer differential from boot anchor:
 *     delta_mK = ((int32_t)sum64 - (int32_t)boot_sum64) * 1044L / 64L */
typedef struct {
    uint16_t adc8_sum64;
    uint32_t v_diode_uv;          /* Raw silicon diode voltage in microvolts */
    int32_t  delta_boot_mk;       /* Differential change vs cold-boot anchor (mK) */
    uint32_t temp_mk;             /* Effective temperature in millikelvin */
    uint32_t vt_nv;               /* Exact SI-2019 V_T = k_B * T / q in nanovolts */
    uint64_t kbt_1e32_j;          /* Exact SI-2019 k_B * T in units of 10^-32 J */
    uint64_t landauer_1bit_pzj;   /* Exact SI-2019 k_B * T * ln(2) in pico-zJ/bit */
    bool     sensor_fault;
} boltzmann_obs_t;

static boltzmann_obs_t evaluate_boltzmann_silicon(int32_t synth_delta_mk) {
    boltzmann_obs_t b;
    b.adc8_sum64 = adc_read_silicon_diode_sum64();
    /* Fault if ADC8 shorted to GND (0) or saturated to 1.1V (>= 64*1000) */
    b.sensor_fault = (b.adc8_sum64 < 6400u) || (b.adc8_sum64 > 64000u);

    /* Raw diode microvolts: sum64 * 1,100,000 uV / (64 * 1024) = sum64 * 1,100,000 / 65,536 */
    b.v_diode_uv = (uint32_t)(((uint64_t)b.adc8_sum64 * 1100000ULL) >> 16u);

    int32_t diff_counts = (int32_t)b.adc8_sum64 - (int32_t)g_boot_adc8_sum64;
    b.delta_boot_mk = (diff_counts * 1044L) / 64L;

    int32_t t_signed = (int32_t)g_anchor_temp_mk + b.delta_boot_mk + synth_delta_mk;
    if (t_signed < 0L) {
        b.temp_mk      = 0UL;
        b.sensor_fault = true;
    } else {
        b.temp_mk = (uint32_t)t_signed;
    }

    /* Exact SI-2019 integer arithmetic (0 float):
     *   1. k_B * T = 1,380,649 * T_mK  [in 10^-32 J]
     *   2. V_T = (k_B * T) / q = (1,380,649 * 100,000 * T_mK) / 1,602,176,634 [in nanovolts = 10^-9 V]
     *   3. E_Landauer(1 bit) = 9,569,930 * T_mK [in pico-zeptojoules = 10^-33 J] */
    b.kbt_1e32_j        = SI_KB_MANTISSA * (uint64_t)b.temp_mk;
    b.vt_nv             = (uint32_t)((SI_KB_MANTISSA * 100000ULL * (uint64_t)b.temp_mk) / SI_ELEM_CHARGE_MANTISSA);
    b.landauer_1bit_pzj = SI_KB_LN2_PICO_ZJ_MK * (uint64_t)b.temp_mk;
    return b;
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

static void sample_copper_loop_mv(uint8_t *out_pinb, uint16_t *out_meas_mv, uint16_t *out_vcc_mv) {
    delay_us_approx(60u);
    uint8_t  pinb_now = (uint8_t)(PINB & PORTB_ALL_MASK);
    uint16_t vcc_mv   = measure_vcc_rail_mv();
    uint16_t adc_raw  = adc_read_avcc_channel(0x00u, false);
    uint16_t meas_mv  = (uint16_t)(((uint32_t)adc_raw * (uint32_t)vcc_mv) / 1023UL);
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

static int32_t unpack_i32_le(const uint8_t *p) {
    return (int32_t)unpack_u32_le(p);
}

static void handle_line(const char *line, uint16_t len) {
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
        send_crc_line("ERR:CRC", 7u);
        return;
    }

    char cmd = line[0];

    /* 'T' — Pure non-invasive Boltzmann silicon diode probe (for live thumb-warmth test!) */
    if (cmd == 'T' && body_len == 1u) {
        boltzmann_obs_t b = evaluate_boltzmann_silicon(0L);
        uint8_t  pinb_now = 0u;
        uint16_t meas_mv  = 0u;
        uint16_t vcc_mv   = 0u;
        sample_copper_loop_mv(&pinb_now, &meas_mv, &vcc_mv);

        char out[128];
        uint16_t pos = 0u;
        buf_append_str(out, &pos, "B:");
        buf_append_u64_dec(out, &pos, b.adc8_sum64);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, b.v_diode_uv);
        buf_append_char(out, &pos, ':');
        buf_append_i32_dec(out, &pos, b.delta_boot_mk);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, b.temp_mk);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, b.vt_nv);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, b.kbt_1e32_j);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, b.landauer_1bit_pzj);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, meas_mv);
        send_crc_line(out, pos);
        return;
    }

    /* 'I:<tau_hex8>:<anchor_mk_hex8>' — Initialize stack + capture cold-boot ADC8 baseline */
    if (cmd == 'I' && body_len == 19u && line[1] == ':' && line[10] == ':') {
        uint8_t b_tau[4], b_anc[4];
        if (!parse_hex_bytes(&line[2], 8u, b_tau) || !parse_hex_bytes(&line[11], 8u, b_anc)) {
            send_crc_line("ERR:ARG", 7u);
            return;
        }
        uint32_t tau = ((uint32_t)b_tau[0] << 24u) | ((uint32_t)b_tau[1] << 16u) |
                       ((uint32_t)b_tau[2] << 8u)  | (uint32_t)b_tau[3];
        uint32_t anc = ((uint32_t)b_anc[0] << 24u) | ((uint32_t)b_anc[1] << 16u) |
                       ((uint32_t)b_anc[2] << 8u)  | (uint32_t)b_anc[3];

        cli();
        EIMSK &= (uint8_t)~(1u << INT0);
        PORTB  = 0x00u;
        ccs_stack_init(&g_ctx, tau);
        g_isr_fired             = 0u;
        g_isr_cut_cycles        = 0u;
        g_anchor_temp_mk        = anc;
        g_cum_landauer_zj_micro = 0ULL;
        DDRD  &= (uint8_t)~(1u << PD2);
        PORTD |= (1u << PD2);
        EICRA  = (1u << ISC01);
        EIFR   = (1u << INTF0);
        EIMSK |= (1u << INT0);
        sei();

        g_jumper_d8_a0    = detect_d8_to_a0_jumper();
        g_boot_adc8_sum64 = adc_read_silicon_diode_sum64();
        boltzmann_obs_t b = evaluate_boltzmann_silicon(0L);

        uint8_t  pinb_now = 0u;
        uint16_t meas_mv  = 0u;
        uint16_t vcc_mv   = 0u;
        sample_copper_loop_mv(&pinb_now, &meas_mv, &vcc_mv);

        char out[96];
        uint16_t pos = 0u;
        buf_append_str(out, &pos, "OK:INIT:");
        buf_append_u64_dec(out, &pos, vcc_mv);
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, g_jumper_d8_a0 ? '1' : '0');
        buf_append_char(out, &pos, ':');
        buf_append_hex8(out, &pos, pinb_now);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, g_boot_adc8_sum64);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, b.v_diode_uv);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, b.vt_nv);
        send_crc_line(out, pos);
        return;
    }

    /* 'S:<114 hex chars (57 bytes: 53B frame + 4B synth_delta_mk_le)>' */
    if (cmd == 'S' && body_len == 116u && line[1] == ':') {
        uint8_t raw[57];
        if (!parse_hex_bytes(&line[2], 114u, raw)) {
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
        int32_t synth_delta_mk  = unpack_i32_le(&raw[53]);

        /* 1. Sample Boltzmann on-die diode first (before step_cycles Timer1 window) */
        boltzmann_obs_t b = evaluate_boltzmann_silicon(synth_delta_mk);

        /* Couple thermal envelope into frame BEFORE gate evaluation:
         *   - Sensor fault, cryo underflow (< -40 C), or thermal runaway (> +85 C) -> async_kill_n = false (KILL!)
         *   - High silicon temperature warning (>= +70 C = 343.15 K) -> withhold mandate_granted (HOLD!) */
        if (b.sensor_fault || (b.temp_mk < THERM_MIN_MK) || (b.temp_mk > THERM_MAX_KILL_MK)) {
            in.async_kill_n = false;
        } else if (b.temp_mk >= THERM_HOLD_WARN_MK) {
            in.mandate_granted = false;
        }

        /* 2. Run 6-layer consequence sluice + pin drive under 16 MHz Timer1 */
        TCNT1 = 0u;
        ccs_step_out_t step_out = ccs_stack_step(&g_ctx, &in);
        apply_stack_pins(&step_out);
        uint16_t step_cycles = TCNT1;

        /* 3. Account Landauer bit-erasure heat in rontojoules (10^-27 J):
         *    62 pruned bits * landauer_1bit_pzj (10^-33 J) / 1,000,000 = rJ */
        uint64_t step_rj = (PRUNED_BITS_PER_STEP * b.landauer_1bit_pzj) / 1000000ULL;
        g_cum_landauer_zj_micro += step_rj;

        /* 4. Verify physical D8 -> A0 copper loop feedback! */
        uint8_t  pinb_now = 0u;
        uint16_t meas_mv  = 0u;
        uint16_t vcc_mv   = 0u;
        sample_copper_loop_mv(&pinb_now, &meas_mv, &vcc_mv);

        bool loop_fault = false;
        if (g_jumper_d8_a0) {
            if (step_out.q_open && (meas_mv < 4000u)) {
                loop_fault = true; /* Broken wire D8 -> A0 while OPEN! */
            } else if (!step_out.q_open && (meas_mv > 150u)) {
                loop_fault = true; /* External voltage backfeed while 0.00 V! */
            }
            if (loop_fault) {
                PORTB = (uint8_t)(PB4_PIN12_KILL | PB1_PIN9_COOL);
                (void)ccs_async_kill_assert(&g_ctx);
                g_ctx.kill_latched  = true;
                g_ctx.cooldown_cnt  = CCS_COOLDOWN_STEPS;
                step_out.verdict    = CCS_STACK_KILL;
                step_out.q_open     = false;
                step_out.u_out      = 0;
                step_out.kill_latched   = true;
                step_out.cooling_active = true;
                step_out.hpis_vec   = ccs_live_hpis_vec(&g_ctx);
                sample_copper_loop_mv(&pinb_now, &meas_mv, &vcc_mv);
            }
        }

        if (!step_out.kill_latched) {
            EIFR   = (1u << INTF0);
            EIMSK |= (1u << INT0);
        }

        char out[150];
        uint16_t pos = 0u;
        buf_append_str(out, &pos, "R:");
        buf_append_hex8(out, &pos, step_out.verdict);
        buf_append_char(out, &pos, ':');
        buf_append_char(out, &pos, "0123456789ABCDEF"[step_out.hpis_vec & 0x0Fu]);
        buf_append_char(out, &pos, ':');
        buf_append_i32_dec(out, &pos, step_out.u_out);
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
        buf_append_u64_dec(out, &pos, step_out.wal_count);
        buf_append_char(out, &pos, ':');
        buf_append_hex8(out, &pos, pinb_now);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, meas_mv);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, b.adc8_sum64);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, b.temp_mk);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, b.vt_nv);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, b.landauer_1bit_pzj);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, g_cum_landauer_zj_micro);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, step_cycles);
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
            (void)ccs_async_kill_assert(&g_ctx);
        }

        uint8_t  hpis_now = ccs_live_hpis_vec(&g_ctx);
        bool     q_open   = g_ctx.q_open_reg && g_ctx.async_kill_ok;
        bool     kl       = g_ctx.kill_latched || !g_ctx.async_kill_ok;
        bool     cool     = (g_ctx.cooldown_cnt > 0u) || !g_ctx.async_kill_ok;
        uint8_t  pinb_now = 0u;
        uint16_t meas_mv  = 0u;
        uint16_t vcc_mv   = 0u;
        sample_copper_loop_mv(&pinb_now, &meas_mv, &vcc_mv);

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
        buf_append_u64_dec(out, &pos, meas_mv);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, g_isr_cut_cycles);
        buf_append_char(out, &pos, ':');
        buf_append_u64_dec(out, &pos, cut_ps);
        send_crc_line(out, pos);
        return;
    }

    send_crc_line("ERR:CMD", 7u);
}

int main(void) {
    cli();
    DDRB  = PORTB_ALL_MASK;
    PORTB = 0x00u;

    DDRD  &= (uint8_t)~(1u << PD2);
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
    g_jumper_d8_a0    = detect_d8_to_a0_jumper();
    PORTB             = 0x00u;
    g_boot_adc8_sum64 = adc_read_silicon_diode_sum64();

    ccs_stack_init(&g_ctx, 100u);
    uart_init_115200();

    EICRA  = (1u << ISC01);
    EIFR   = (1u << INTF0);
    EIMSK |= (1u << INT0);
    sei();

    uart_puts("READY:C119_BOLTZMANN_SILICON_v1\n");

    char     rx_buf[148];
    uint16_t rx_len = 0u;

    for (;;) {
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

            if (c == '\r') continue;
            if (c == '\n') {
                rx_buf[rx_len] = '\0';
                if (rx_len > 0u) {
                    handle_line(rx_buf, rx_len);
                }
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
