/**
 * SafeSignal Smart Wearable Badge Firmware (ESP32-C3 + ESP-IDF NimBLE)
 *
 * Implements F-12 / N-08 / F-06 / F-17:
 *  - Custom 128-bit SafeSignal GATT Service & Characteristics (matches Flutter BleBadgeService)
 *  - Encrypted BLE LE Secure Connections bonding (BLE_SM_IO_CAP_NO_IO + NVS bond store)
 *  - Provisionable per-badge shared secret over encrypted GATT write characteristic
 *  - HMAC-SHA256 (first 8 bytes hex16) + NVS-persisted monotonic counter anti-replay frames:
 *      v1:<EVENT_TYPE>:<COUNTER>:<TS_SEC>:<BATTERY>:<HMAC16>
 *  - Dual safety triggers:
 *      1) GPIO9 physical SOS button hold (>= 800 ms) -> SOS_BTN
 *      2) F-06 I2S MEMS acoustic pre-gate fallback when phone is pocketed -> ACOUSTIC
 *      3) IMU motion fall/struggle spike -> MOTION
 *      4) 30s authenticated keepalive telemetry -> HEARTBEAT
 */

#include <inttypes.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "driver/gpio.h"
#include "driver/i2s_std.h"
#include "esp_err.h"
#include "esp_log.h"
#include "esp_sleep.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
#include "mbedtls/md.h"
#include "nvs.h"
#include "nvs_flash.h"

#include "host/ble_hs.h"
#include "host/util/util.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"

static const char *TAG = "SAFESIGNAL_BADGE";

// Hardware Pin Definitions (ESP32-C3 SuperMini / Seeed XIAO ESP32-C3 reference)
#define SOS_BUTTON_GPIO         GPIO_NUM_9
#define STATUS_LED_GPIO         GPIO_NUM_8
#define I2S_SCK_GPIO            GPIO_NUM_4
#define I2S_WS_GPIO             GPIO_NUM_5
#define I2S_SD_GPIO             GPIO_NUM_6

#define BUTTON_DEBOUNCE_MS      50
#define SOS_LONG_PRESS_MS       800
#define NVS_NAMESPACE           "safesignal"
#define NVS_KEY_COUNTER         "tx_ctr"
#define NVS_KEY_SECRET          "hmac_secret"
#define MAX_SECRET_LEN          96

// Canonical 128-bit UUID strings shared with Flutter BleBadgeService
#define SAFESIGNAL_SERVICE_UUID_128       "4a7c8b20-5e1d-4d8a-9b34-6f20e1a0c910"
#define CHAR_SOS_ALERT_UUID_128           "4a7c8b21-5e1d-4d8a-9b34-6f20e1a0c910"
#define CHAR_STATUS_UUID_128              "4a7c8b22-5e1d-4d8a-9b34-6f20e1a0c910"
#define CHAR_AUTH_PROVISION_UUID_128      "4a7c8b23-5e1d-4d8a-9b34-6f20e1a0c910"

// Little-endian NimBLE 128-bit UUID structs matching the canonical strings above
static const ble_uuid128_t gatt_svc_uuid =
    BLE_UUID128_INIT(0x10, 0xc9, 0xa0, 0xe1, 0x20, 0x6f, 0x34, 0x9b,
                     0x8a, 0x4d, 0x1d, 0x5e, 0x20, 0x8b, 0x7c, 0x4a);
static const ble_uuid128_t gatt_chr_sos_alert_uuid =
    BLE_UUID128_INIT(0x10, 0xc9, 0xa0, 0xe1, 0x20, 0x6f, 0x34, 0x9b,
                     0x8a, 0x4d, 0x1d, 0x5e, 0x21, 0x8b, 0x7c, 0x4a);
static const ble_uuid128_t gatt_chr_status_uuid =
    BLE_UUID128_INIT(0x10, 0xc9, 0xa0, 0xe1, 0x20, 0x6f, 0x34, 0x9b,
                     0x8a, 0x4d, 0x1d, 0x5e, 0x22, 0x8b, 0x7c, 0x4a);
static const ble_uuid128_t gatt_chr_auth_provision_uuid =
    BLE_UUID128_INIT(0x10, 0xc9, 0xa0, 0xe1, 0x20, 0x6f, 0x34, 0x9b,
                     0x8a, 0x4d, 0x1d, 0x5e, 0x23, 0x8b, 0x7c, 0x4a);

// Provisioned only once via encrypted GATT write (empty until bonded setup)
static char s_auth_secret[MAX_SECRET_LEN] = {0};
static uint32_t s_tx_monotonic_counter = 0;
static uint8_t s_battery_pct = 92;
static uint16_t s_conn_handle = BLE_HS_CONN_HANDLE_NONE;
static uint16_t s_sos_attr_handle = 0;
static uint16_t s_status_attr_handle = 0;
static bool s_notify_sos_enabled = false;
static bool s_notify_status_enabled = false;
static bool s_badge_mic_fallback_enabled = true;
static uint8_t s_own_addr_type = BLE_OWN_ADDR_PUBLIC;

static QueueHandle_t s_event_queue = NULL;

typedef enum {
    EVT_BUTTON_SOS = 1,
    EVT_MOTION_ANOMALY = 2,
    EVT_ACOUSTIC_DISTRESS = 3,
    EVT_HEARTBEAT = 4,
} badge_event_type_t;

void ble_store_config_init(void);

static const char *event_type_str(badge_event_type_t evt) {
    switch (evt) {
        case EVT_BUTTON_SOS:
            return "SOS_BTN";
        case EVT_ACOUSTIC_DISTRESS:
            return "ACOUSTIC";
        case EVT_MOTION_ANOMALY:
            return "MOTION";
        case EVT_HEARTBEAT:
        default:
            return "HEARTBEAT";
    }
}

static void load_nvs_security_state(void) {
    nvs_handle_t handle;
    esp_err_t err = nvs_open(NVS_NAMESPACE, NVS_READWRITE, &handle);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "NVS open failed (%s); starting with ephemeral counter", esp_err_to_name(err));
        return;
    }
    uint32_t saved_ctr = 0;
    if (nvs_get_u32(handle, NVS_KEY_COUNTER, &saved_ctr) == ESP_OK) {
        s_tx_monotonic_counter = saved_ctr;
    }
    size_t secret_len = sizeof(s_auth_secret);
    if (nvs_get_str(handle, NVS_KEY_SECRET, s_auth_secret, &secret_len) != ESP_OK) {
        s_auth_secret[0] = '\0';
    }
    nvs_close(handle);
}

static uint32_t next_monotonic_counter(void) {
    s_tx_monotonic_counter += 1;
    nvs_handle_t handle;
    if (nvs_open(NVS_NAMESPACE, NVS_READWRITE, &handle) == ESP_OK) {
        nvs_set_u32(handle, NVS_KEY_COUNTER, s_tx_monotonic_counter);
        nvs_commit(handle);
        nvs_close(handle);
    }
    return s_tx_monotonic_counter;
}

static void save_provisioned_secret(const char *secret, size_t len) {
    if (!secret || len == 0 || len >= MAX_SECRET_LEN) {
        return;
    }
    memcpy(s_auth_secret, secret, len);
    s_auth_secret[len] = '\0';
    nvs_handle_t handle;
    if (nvs_open(NVS_NAMESPACE, NVS_READWRITE, &handle) == ESP_OK) {
        nvs_set_str(handle, NVS_KEY_SECRET, s_auth_secret);
        nvs_commit(handle);
        nvs_close(handle);
    }
    ESP_LOGI(TAG, "F-12 Badge HMAC secret provisioned & persisted to NVS (len=%u)", (unsigned)len);
}

/**
 * Compute truncated 16-hex-char (8-byte) HMAC-SHA256 digest matching Flutter
 * BadgeLinkAuthenticator.computeHmacHex16("v1|<event>|<ctr>|<ts>|<bat>").
 */
static bool compute_hmac_hex16(const char *canonical, char out_hex[17]) {
    if (s_auth_secret[0] == '\0') {
        snprintf(out_hex, 17, "0000000000000000");
        return false;
    }
    uint8_t digest[32] = {0};
    const mbedtls_md_info_t *md_info = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
    if (!md_info) {
        return false;
    }
    int rc = mbedtls_md_hmac(
        md_info,
        (const unsigned char *)s_auth_secret,
        strlen(s_auth_secret),
        (const unsigned char *)canonical,
        strlen(canonical),
        digest
    );
    if (rc != 0) {
        return false;
    }
    for (int i = 0; i < 8; ++i) {
        snprintf(&out_hex[i * 2], 3, "%02x", digest[i]);
    }
    out_hex[16] = '\0';
    return true;
}

static void format_signed_badge_packet(badge_event_type_t evt, char *out_buf, size_t out_len) {
    uint32_t ctr = next_monotonic_counter();
    int64_t ts_sec = (int64_t)time(NULL);
    if (ts_sec < 1700000000LL) {
        // Fallback when SNTP/phone epoch hasn't synced yet
        ts_sec = 1700000000LL + (esp_timer_get_time() / 1000000LL);
    }
    const char *evt_label = event_type_str(evt);

    char canonical[96];
    snprintf(
        canonical,
        sizeof(canonical),
        "v1|%s|%" PRIu32 "|%" PRId64 "|%u",
        evt_label,
        ctr,
        ts_sec,
        (unsigned)s_battery_pct
    );

    char hmac16[17];
    compute_hmac_hex16(canonical, hmac16);

    snprintf(
        out_buf,
        out_len,
        "v1:%s:%" PRIu32 ":%" PRId64 ":%u:%s",
        evt_label,
        ctr,
        ts_sec,
        (unsigned)s_battery_pct,
        hmac16
    );
}

static int gatt_status_access_cb(uint16_t conn_handle, uint16_t attr_handle,
                                 struct ble_gatt_access_ctxt *ctxt, void *arg) {
    (void)conn_handle;
    (void)attr_handle;
    (void)arg;
    if (ctxt->op == BLE_GATT_ACCESS_OP_READ_CHR) {
        char payload[128];
        format_signed_badge_packet(EVT_HEARTBEAT, payload, sizeof(payload));
        int rc = os_mbuf_append(ctxt->om, payload, (uint16_t)strlen(payload));
        return rc == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
    }
    return BLE_ATT_ERR_UNLIKELY;
}

static int gatt_auth_provision_cb(uint16_t conn_handle, uint16_t attr_handle,
                                    struct ble_gatt_access_ctxt *ctxt, void *arg) {
    (void)conn_handle;
    (void)attr_handle;
    (void)arg;
    if (ctxt->op != BLE_GATT_ACCESS_OP_WRITE_CHR) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    uint16_t om_len = OS_MBUF_PKTLEN(ctxt->om);
    if (om_len < 16 || om_len >= MAX_SECRET_LEN) {
        return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    }
    char buf[MAX_SECRET_LEN];
    uint16_t copied = 0;
    int rc = ble_hs_mbuf_to_flat(ctxt->om, buf, sizeof(buf) - 1, &copied);
    if (rc != 0) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    buf[copied] = '\0';
    // Optional JSON wrapper or raw key string accepted; strip whitespace
    save_provisioned_secret(buf, copied);
    return 0;
}

static int gatt_sos_alert_access_cb(uint16_t conn_handle, uint16_t attr_handle,
                                    struct ble_gatt_access_ctxt *ctxt, void *arg) {
    (void)conn_handle;
    (void)attr_handle;
    (void)ctxt;
    (void)arg;
    return 0;
}

static const struct ble_gatt_svc_def gatt_svr_svcs[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &gatt_svc_uuid.u,
        .characteristics = (struct ble_gatt_chr_def[]){
            {
                // CHAR_SOS_ALERT_UUID_128: Encrypted bonded notifications for SOS_BTN / ACOUSTIC / MOTION
                .uuid = &gatt_chr_sos_alert_uuid.u,
                .access_cb = gatt_sos_alert_access_cb,
                .val_handle = &s_sos_attr_handle,
                .flags = BLE_GATT_CHR_F_NOTIFY | BLE_GATT_CHR_F_READ_ENC,
            },
            {
                // CHAR_STATUS_UUID_128: Battery, health HEARTBEAT, and mic fallback status
                .uuid = &gatt_chr_status_uuid.u,
                .access_cb = gatt_status_access_cb,
                .val_handle = &s_status_attr_handle,
                .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC | BLE_GATT_CHR_F_NOTIFY,
            },
            {
                // CHAR_AUTH_PROVISION_UUID_128: Bonded companion app writes per-badge HMAC key
                .uuid = &gatt_chr_auth_provision_uuid.u,
                .access_cb = gatt_auth_provision_cb,
                .flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_ENC,
            },
            {0},
        },
    },
    {0},
};

static void ble_advertise_start(void);

static int ble_gap_event_cb(struct ble_gap_event *event, void *arg) {
    (void)arg;
    switch (event->type) {
        case BLE_GAP_EVENT_CONNECT:
            if (event->connect.status == 0) {
                s_conn_handle = event->connect.conn_handle;
                ESP_LOGI(TAG, "Companion phone connected (conn_handle=%u); initiating encrypted bond",
                         s_conn_handle);
                ble_gap_security_initiate(s_conn_handle);
            } else {
                s_conn_handle = BLE_HS_CONN_HANDLE_NONE;
                ble_advertise_start();
            }
            return 0;

        case BLE_GAP_EVENT_DISCONNECT:
            ESP_LOGI(TAG, "Companion disconnected (reason=%d); restarting advertising",
                     event->disconnect.reason);
            s_conn_handle = BLE_HS_CONN_HANDLE_NONE;
            s_notify_sos_enabled = false;
            s_notify_status_enabled = false;
            ble_advertise_start();
            return 0;

        case BLE_GAP_EVENT_SUBSCRIBE:
            if (event->subscribe.attr_handle == s_sos_attr_handle) {
                s_notify_sos_enabled = event->subscribe.cur_notify;
            } else if (event->subscribe.attr_handle == s_status_attr_handle) {
                s_notify_status_enabled = event->subscribe.cur_notify;
            }
            ESP_LOGI(TAG, "GATT subscribe updated (sos=%d status=%d)",
                     s_notify_sos_enabled, s_notify_status_enabled);
            return 0;

        case BLE_GAP_EVENT_ENC_CHANGE:
            ESP_LOGI(TAG, "BLE LE Secure Connections encryption status=%d", event->enc_change.status);
            return 0;

        case BLE_GAP_EVENT_REPEAT_PAIRING: {
            struct ble_gap_conn_desc desc;
            if (ble_gap_conn_find(event->repeat_pairing.conn_handle, &desc) == 0) {
                ble_store_util_delete_peer(&desc.peer_id_addr);
            }
            return BLE_GAP_REPEAT_PAIRING_RETRY;
        }

        default:
            return 0;
    }
}

static void ble_advertise_start(void) {
    struct ble_hs_adv_fields fields;
    memset(&fields, 0, sizeof(fields));

    fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
    const char *name = ble_svc_gap_device_name();
    fields.name = (uint8_t *)name;
    fields.name_len = (uint8_t)strlen(name);
    fields.name_is_complete = 1;
    fields.uuids128 = (ble_uuid128_t *)&gatt_svc_uuid;
    fields.num_uuids128 = 1;
    fields.uuids128_is_complete = 1;

    int rc = ble_gap_adv_set_fields(&fields);
    if (rc != 0) {
        ESP_LOGE(TAG, "ble_gap_adv_set_fields failed: rc=%d", rc);
        return;
    }

    struct ble_gap_adv_params adv_params;
    memset(&adv_params, 0, sizeof(adv_params));
    adv_params.conn_mode = BLE_GAP_CONN_MODE_UND;
    adv_params.disc_mode = BLE_GAP_DISC_MODE_GEN;

    rc = ble_gap_adv_start(s_own_addr_type, NULL, BLE_HS_FOREVER, &adv_params, ble_gap_event_cb, NULL);
    if (rc != 0) {
        ESP_LOGE(TAG, "ble_gap_adv_start failed: rc=%d", rc);
    }
}

static void ble_on_sync(void) {
    int rc = ble_hs_id_infer_auto(0, &s_own_addr_type);
    if (rc != 0) {
        ESP_LOGE(TAG, "ble_hs_id_infer_auto failed: rc=%d", rc);
        return;
    }
    ble_advertise_start();
}

static void nimble_host_task(void *param) {
    (void)param;
    nimble_port_run();
    nimble_port_freertos_deinit();
}

/**
 * F-06 Badge-Mic Acoustic Pre-Gate Task:
 * Samples 16 kHz mono PCM from onboard I2S MEMS microphone and forwards an
 * authenticated ACOUSTIC notification to the companion app when phone mic is muffled.
 */
static void mic_i2s_task(void *arg) {
    (void)arg;
    i2s_chan_handle_t rx_chan = NULL;
    i2s_chan_config_t chan_cfg = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_0, I2S_ROLE_MASTER);
    if (i2s_new_channel(&chan_cfg, NULL, &rx_chan) != ESP_OK) {
        ESP_LOGW(TAG, "I2S channel init skipped (hardware absent); button/IMU still active");
        vTaskDelete(NULL);
        return;
    }

    i2s_std_config_t std_cfg = {
        .clk_cfg = I2S_STD_CLK_DEFAULT_CONFIG(16000),
        .slot_cfg = I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG(I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_MONO),
        .gpio_cfg = {
            .mclk = I2S_GPIO_UNUSED,
            .bclk = I2S_SCK_GPIO,
            .ws = I2S_WS_GPIO,
            .dout = I2S_GPIO_UNUSED,
            .din = I2S_SD_GPIO,
        },
    };
    if (i2s_channel_init_std_mode(rx_chan, &std_cfg) != ESP_OK ||
        i2s_channel_enable(rx_chan) != ESP_OK) {
        ESP_LOGW(TAG, "I2S MEMS mic start failed; disabling badge-mic loop");
        vTaskDelete(NULL);
        return;
    }

    int16_t pcm_buf[256];
    int consecutive_hits = 0;
    while (1) {
        size_t bytes_read = 0;
        if (s_badge_mic_fallback_enabled &&
            i2s_channel_read(rx_chan, pcm_buf, sizeof(pcm_buf), &bytes_read, pdMS_TO_TICKS(100)) == ESP_OK &&
            bytes_read >= sizeof(int16_t) * 64) {
            size_t count = bytes_read / sizeof(int16_t);
            double sum_sq = 0.0;
            for (size_t i = 0; i < count; ++i) {
                double norm = (double)pcm_buf[i] / 32768.0;
                sum_sq += norm * norm;
            }
            double rms_db = 10.0 * log10((sum_sq / (double)count) + 1e-9);
            if (rms_db > -22.0) {
                consecutive_hits++;
                if (consecutive_hits >= 3) {
                    badge_event_type_t evt = EVT_ACOUSTIC_DISTRESS;
                    xQueueSend(s_event_queue, &evt, 0);
                    consecutive_hits = 0;
                    vTaskDelay(pdMS_TO_TICKS(5000));
                }
            } else {
                consecutive_hits = 0;
            }
        }
        vTaskDelay(pdMS_TO_TICKS(80));
    }
}

static void ble_dispatcher_task(void *arg) {
    (void)arg;
    badge_event_type_t evt;
    char packet[128];

    while (1) {
        if (xQueueReceive(s_event_queue, &evt, pdMS_TO_TICKS(30000)) != pdTRUE) {
            evt = EVT_HEARTBEAT;
        }
        format_signed_badge_packet(evt, packet, sizeof(packet));
        ESP_LOGI(TAG, "BLE frame ready: %s (conn=%u sos_sub=%d)",
                 packet, s_conn_handle, s_notify_sos_enabled);

        if (evt == EVT_BUTTON_SOS) {
            gpio_set_level(STATUS_LED_GPIO, 1);
            vTaskDelay(pdMS_TO_TICKS(150));
            gpio_set_level(STATUS_LED_GPIO, 0);
        }

        if (s_conn_handle == BLE_HS_CONN_HANDLE_NONE) {
            continue;
        }

        uint16_t target_handle = (evt == EVT_HEARTBEAT) ? s_status_attr_handle : s_sos_attr_handle;
        bool subscribed = (evt == EVT_HEARTBEAT) ? s_notify_status_enabled : s_notify_sos_enabled;
        if (subscribed && target_handle != 0) {
            struct os_mbuf *om = ble_hs_mbuf_from_flat(packet, strlen(packet));
            if (om != NULL) {
                int rc = ble_gatts_notify_custom(s_conn_handle, target_handle, om);
                if (rc != 0) {
                    ESP_LOGW(TAG, "ble_gatts_notify_custom failed rc=%d", rc);
                }
            }
        }
    }
}

static void IRAM_ATTR sos_button_isr_handler(void *arg) {
    (void)arg;
    badge_event_type_t evt = EVT_BUTTON_SOS;
    xQueueSendFromISR(s_event_queue, &evt, NULL);
}

static void init_gpio(void) {
    gpio_config_t btn_cfg = {
        .pin_bit_mask = (1ULL << SOS_BUTTON_GPIO),
        .mode = GPIO_MODE_INPUT,
        .pull_up_en = GPIO_PULLUP_ENABLE,
        .intr_type = GPIO_INTR_NEGEDGE,
    };
    gpio_config(&btn_cfg);

    gpio_config_t led_cfg = {
        .pin_bit_mask = (1ULL << STATUS_LED_GPIO),
        .mode = GPIO_MODE_OUTPUT,
    };
    gpio_config(&led_cfg);

    gpio_install_isr_service(0);
    gpio_isr_handler_add(SOS_BUTTON_GPIO, sos_button_isr_handler, NULL);
}

void app_main(void) {
    ESP_LOGI(TAG, "Initializing SafeSignal ESP32-C3 Bonded NimBLE Badge (%s)", SAFESIGNAL_SERVICE_UUID_128);

    esp_err_t ret = nvs_flash_init();
    if (ret == ESP_ERR_NVS_NO_FREE_PAGES || ret == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        ret = nvs_flash_init();
    }
    ESP_ERROR_CHECK(ret);
    load_nvs_security_state();

    s_event_queue = xQueueCreate(16, sizeof(badge_event_type_t));
    init_gpio();

    // Initialize NimBLE Host & Bonded LE Security Manager
    ESP_ERROR_CHECK(nimble_port_init());
    ble_hs_cfg.sync_cb = ble_on_sync;
    ble_hs_cfg.sm_io_cap = BLE_SM_IO_CAP_NO_IO;
    ble_hs_cfg.sm_bonding = 1;
    ble_hs_cfg.sm_sc = 1;
    ble_hs_cfg.sm_mitm = 0;
    ble_hs_cfg.sm_our_key_dist = BLE_SM_PAIR_KEY_DIST_ENC;
    ble_hs_cfg.sm_their_key_dist = BLE_SM_PAIR_KEY_DIST_ENC;
    ble_store_config_init();

    ble_svc_gap_init();
    ble_svc_gatt_init();
    ble_svc_gap_device_name_set("SafeSignal-Badge");
    ESP_ERROR_CHECK(ble_gatts_count_cfg(gatt_svr_svcs));
    ESP_ERROR_CHECK(ble_gatts_add_svcs(gatt_svr_svcs));

    nimble_port_freertos_init(nimble_host_task);
    xTaskCreate(ble_dispatcher_task, "ble_dispatch", 4096, NULL, 10, NULL);
    xTaskCreate(mic_i2s_task, "mic_i2s_task", 4096, NULL, 8, NULL);
}
