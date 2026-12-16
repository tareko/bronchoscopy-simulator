// =============================================================================
//  Bronchoscopy Simulator — Vive scope prop controller
//  Reads the deflection lever with an AS5600 magnetic encoder and presents it
//  as a HID joystick axis, so the simulator needs no serial plumbing.
//
//  Board : Raspberry Pi Pico / RP2040-Zero (Arduino-Pico core 4.x)
//          Board manager: "Raspberry Pi Pico/RP2040" by Earle Philhower
//  Wiring:
//          AS5600 VCC -> 3V3          AS5600 SDA -> GP4
//          AS5600 GND -> GND          AS5600 SCL -> GP5
//          AS5600 DIR -> GND          (flip to 3V3 if the axis is inverted)
//  Magnet:  Ø6 x 2.5 mm diametric, centred on the lever pivot, 1.5-3 mm gap.
//
//  Behaviour:
//    * first boot (or holding the lever forward at boot) enters calibration:
//      sweep the lever to both stops within 8 seconds
//    * send '#' over serial (115200 baud) to enter calibration at any time
//    * calibration is stored in flash; subsequent boots are silent
//    * the axis is centred, deadzoned and clamped; raw angle is printed at
//      115200 baud for diagnostics
//
//  Axis convention: -32767 = full up/back, 0 = centred, +32767 = full forward.
//  Set AXIS_RANGE if your joystick stack expects 0..1023 instead.
// =============================================================================

#include <Wire.h>
#include <EEPROM.h>
#include <Joystick.h>

#define AS5600_ADDR 0x36
#define PIN_SDA 4
#define PIN_SCL 5
#define AXIS_RANGE 32767      // arduino-pico Joystick axis scale
#define DEADZONE 0.03f
#define CALIBRATION_MS 8000
#define MAGIC 0x42A5          // bump when the stored format changes

struct Calibration {
  uint16_t magic;
  uint16_t centre;
  uint16_t half_span;
};

Calibration cal;
bool calibrating = false;
uint32_t cal_start = 0;
// Calibration is tracked as signed deltas from the angle seen when calibration
// started, so the 12-bit sensor wrap (4095 -> 0) does not corrupt the span.
uint16_t cal_ref = 0;
int cal_dmin = 0, cal_dmax = 0;

uint16_t read_raw_angle() {
  Wire.beginTransmission(AS5600_ADDR);
  Wire.write(0x0C);                 // RAW_ANGLE high byte
  if (Wire.endTransmission(false) != 0) return 0;
  if (Wire.requestFrom(AS5600_ADDR, 2) != 2) return 0;
  uint16_t hi = Wire.read();
  uint16_t lo = Wire.read();
  return ((hi << 8) | lo) & 0x0FFF; // 12-bit
}

void load_calibration() {
  EEPROM.get(0, cal);
  if (cal.magic != MAGIC || cal.half_span < 100) {
    Serial.println(F("no calibration stored"));
    calibrating = true;
  }
}

void save_calibration() {
  EEPROM.put(0, cal);
  EEPROM.commit();
  Serial.println(F("calibration saved"));
}

void start_calibration() {
  calibrating = true;
  cal_start = millis();
  cal_ref = read_raw_angle();
  cal_dmin = 0;
  cal_dmax = 0;
  Serial.println(F("CALIBRATION: sweep the lever to both stops (8 s)"));
}

void finish_calibration() {
  int span = cal_dmax - cal_dmin;
  if (span < 200) {
    Serial.println(F("calibration failed: not enough travel, retrying"));
    start_calibration();
    return;
  }
  cal.magic = MAGIC;
  int centre_delta = (cal_dmin + cal_dmax) / 2;
  int centre = ((int)cal_ref + centre_delta) % 4096;
  if (centre < 0) centre += 4096;
  cal.centre = (uint16_t)centre;
  cal.half_span = (uint16_t)(span / 2);
  calibrating = false;
  save_calibration();
  Serial.print(F("centre="));
  Serial.print(cal.centre);
  Serial.print(F(" half_span="));
  Serial.println(cal.half_span);
}

float lever_normalised(uint16_t raw) {
  if (cal.half_span == 0) return 0.0f;
  // Signed modular difference keeps working across the 0/4095 wrap.
  int16_t delta = (int16_t)(raw - cal.centre);
  float v = (float)delta / (float)cal.half_span;
  v = constrain(v, -1.0f, 1.0f);
  float magnitude = fabsf(v);
  if (magnitude <= DEADZONE) return 0.0f;
  // Rescale so the deadzone edge maps to 0 and full travel stays 1, matching
  // LeverMapper.map_axis() on the Godot side.
  magnitude = (magnitude - DEADZONE) / (1.0f - DEADZONE);
  magnitude = constrain(magnitude, 0.0f, 1.0f);
  return (v >= 0.0f) ? magnitude : -magnitude;
}

void setup() {
  Serial.begin(115200);
  Wire.setSDA(PIN_SDA);
  Wire.setSCL(PIN_SCL);
  Wire.begin();
  Wire.setClock(400000);
  EEPROM.begin(64);
  load_calibration();

  Joystick.begin();
  Joystick.useManualSend(true);
  Serial.print(F("prop controller up; "));
  if (calibrating) {
    start_calibration();
  } else {
    // Holding the lever forward while resetting enters calibration; useful
    // when the magnet/lever has been re-seated and the stored calibration is stale.
    uint16_t boot_raw = read_raw_angle();
    if (lever_normalised(boot_raw) > 0.8f) {
      Serial.println(F("lever held forward at boot: entering calibration"));
      start_calibration();
    } else {
      Serial.print(F("centre="));
      Serial.println(cal.centre);
    }
  }
}

void loop() {
  // '#' over serial re-enters calibration without erasing flash.
  if (Serial.available() > 0) {
    if (Serial.read() == '#') start_calibration();
  }

  uint16_t raw = read_raw_angle();
  if (calibrating) {
    int16_t delta = (int16_t)(raw - cal_ref);
    cal_dmin = min(cal_dmin, (int)delta);
    cal_dmax = max(cal_dmax, (int)delta);
    if (millis() - cal_start > CALIBRATION_MS) finish_calibration();
  }
  float lever = calibrating ? 0.0f : lever_normalised(raw);

  Joystick.x((int)(lever * AXIS_RANGE));
  Joystick.send_now();

  static uint32_t last = 0;
  if (millis() - last > 250) {
    last = millis();
    Serial.print(F("raw="));
    Serial.print(raw);
    Serial.print(F(" lever="));
    Serial.print(lever, 3);
    if (calibrating) {
      Serial.print(F(" calibrating dmin="));
      Serial.print(cal_dmin);
      Serial.print(F(" dmax="));
      Serial.print(cal_dmax);
    }
    Serial.println();
  }
  delay(5);   // ~200 Hz, plenty for a thumb lever
}
