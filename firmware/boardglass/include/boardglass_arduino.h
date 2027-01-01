/* Boardglass for Arduino: include it in one file, then boardglass_arduino(bg, Serial). */
#pragma once
#include <Arduino.h>
#include "boardglass.h"
#if BOARDGLASS_ENABLED
static Stream *boardglass_stream;
static uint32_t boardglass_micros_() { return micros(); }
static int boardglass_read_(void *to, size_t most)
{
    int n = 0;
    while ((size_t)n < most && boardglass_stream->available()) static_cast<char *>(to)[n++] = (char)boardglass_stream->read();
    return n;
}
static void boardglass_write_(const void *from, size_t n) { boardglass_stream->write(static_cast<const uint8_t *>(from), n); }
#if defined(ESP32)
static uint32_t boardglass_heap_() { return ESP.getFreeHeap(); }
static uint32_t boardglass_least_() { return ESP.getMinFreeHeap(); }
#endif
static inline void boardglass_arduino(boardglass_config_t &c, Stream &s)
{
    boardglass_stream = &s;
    c.micros = boardglass_micros_;
    c.read = boardglass_read_;
    c.write = boardglass_write_;
#if defined(ESP32)
    c.heap_free = boardglass_heap_;
    c.heap_least = boardglass_least_;
#endif
}
#else
static inline void boardglass_arduino(boardglass_config_t &, Stream &) {}
#endif
