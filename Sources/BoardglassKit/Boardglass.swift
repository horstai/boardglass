import Foundation

public enum Boardglass {
    public static let version = "0.1.0"
    public static let home = "https://github.com/horstai/boardglass"

    public static let idf = """
    #include "boardglass_lvgl.h"

    // once your display and touch work
    boardglass_config_t bg = { .name = "My gadget", .board = "ESP32-S3", .version = "1.0" };
    boardglass_esp_idf(&bg);
    boardglass_lvgl_start(&bg, lv_display_get_default(), lv_indev_get_next(NULL));
    """

    public static let arduino = """
    #include <boardglass_lvgl.h>
    #include <boardglass_arduino.h>

    // at the end of setup()
    boardglass_config_t bg = {};
    bg.name = "My gadget"; bg.board = "ESP32-S3"; bg.version = "1.0";
    boardglass_arduino(bg, Serial);
    boardglass_lvgl_start(&bg, lv_display_get_default(), lv_indev_get_next(NULL));
    """

    public static let prompt = "Add the Boardglass library (\(home)) to this firmware so you can see and test its screen. Call Boardglass's setup tool for the steps, build, flash with its flash tool, and show me a screenshot."

    /// What the setup tool answers.
    public static let setup = """
    Boardglass needs a small C library in the firmware, which mirrors the screen over the USB cable. It works with LVGL 9 out of the box, and with anything else that draws RGB565. Use it in development builds: BOARDGLASS_ENABLED=0 takes all of it out.

    1. ESP-IDF: copy firmware/boardglass from \(home) into the project's components folder, and add boardglass to REQUIRES of the component that sets the screen up. Then:

    \(idf)

    Set .round = true for a round screen. Call it from the task that runs lv_timer_handler, or while holding LVGL's lock.

    2. Arduino: copy the same folder into the libraries folder. Then:

    \(arduino)

    Call Serial.setTxBufferSize(4096) before Serial.begin. On a board with a USB-to-serial chip use a high speed, such as 921600, and choose the same in Boardglass.

    3. Without LVGL: fill in the width, height, swapped and redraw of boardglass_config_t, pass what you draw to boardglass_pixels, mark frames with boardglass_frame_begin and _end, ask boardglass_touch before your touch driver, and call boardglass_poll in the loop. boardglass.h explains each.

    4. A simulator: any program that does the same with boardglass_posix(&bg) instead, and keeps running. Start it with start_simulator. examples/demo is one.

    The screen's copy takes width x height x 2 bytes while somebody looks, usually in PSRAM. If there isn't room, give borrow_screen a buffer the firmware can spare.
    Then flash, and list_devices says "live".
    """
}
