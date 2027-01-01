/* ESP-IDF, over the console's cable: the chip's own USB where there is one, else the UART. */
#include "boardglass.h"
#if BOARDGLASS_ENABLED && defined(ESP_PLATFORM) && !defined(ARDUINO)
#include "esp_heap_caps.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "sdkconfig.h"

static uint32_t micros(void) { return (uint32_t)esp_timer_get_time(); }
static uint32_t heap_free(void) { return (uint32_t)heap_caps_get_free_size(MALLOC_CAP_DEFAULT); }
static uint32_t heap_least(void) { return (uint32_t)heap_caps_get_minimum_free_size(MALLOC_CAP_DEFAULT); }

#if CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG
#include "driver/usb_serial_jtag.h"
#include "driver/usb_serial_jtag_vfs.h"
static bool gone;   /* nobody reads: don't hold the screen up for each line */
static void open_line(void)
{
    if (!usb_serial_jtag_is_driver_installed()) {
        usb_serial_jtag_driver_config_t c = { .tx_buffer_size = 8192, .rx_buffer_size = 512 };
        usb_serial_jtag_driver_install(&c);
    }
    usb_serial_jtag_vfs_use_driver();
}
static int read_in(void *to, size_t most) { const int n = usb_serial_jtag_read_bytes(to, most, 0); if (n > 0) gone = false; return n; }
static void write_out(const void *from, size_t n) { if (!gone) gone = !usb_serial_jtag_write_bytes(from, n, pdMS_TO_TICKS(300)); }
static bool offer_out(const void *from, size_t n) { return !gone && usb_serial_jtag_write_bytes(from, n, 0) == (int)n; }
#else
#include "driver/uart.h"
#include "driver/uart_vfs.h"
#define PORT CONFIG_ESP_CONSOLE_UART_NUM
static void open_line(void)
{
    if (!uart_is_driver_installed(PORT)) uart_driver_install(PORT, 512, 4096, 0, NULL, 0);
    uart_vfs_dev_use_driver(PORT);
}
static int read_in(void *to, size_t most) { return uart_read_bytes(PORT, to, most, 0); }
static void write_out(const void *from, size_t n) { uart_write_bytes(PORT, from, n); }
static bool offer_out(const void *from, size_t n)
{
    size_t room = 0;
    return uart_get_tx_buffer_free_size(PORT, &room) == ESP_OK && room > n + 64 && uart_write_bytes(PORT, from, n) == (int)n;
}
#endif

void boardglass_esp_idf(boardglass_config_t *c)
{
    open_line();
    c->micros = micros;
    c->read = read_in;
    c->write = write_out;
    c->offer = offer_out;
    c->heap_free = heap_free;
    c->heap_least = heap_least;
}
#endif
