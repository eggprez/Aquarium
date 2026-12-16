//  A light and a buzzer switched together, to find what an iPhone's own
//  camera and microphone add to Measure Apple TV sync (`SyncCalibration`).
//  For any Arduino-style board. README.md has the wiring and the steps.
//
//  Once a second or so the flash LED lights for 1/60 s and the buzzer sounds
//  1 kHz for 42 ms, as the 60 fps sync clip does. The buzzer starts 1 ms
//  after the light: the clip's beep fades in over 2 ms and the detector takes
//  half of that off, which this buzzer, starting at full height, doesn't have.

const int STEADY = 8;   // LED, always lit: the white the exposure is set by
const int FLASH = 9;    // LED of the same kind: the flash
const int BUZZER = 10;  // passive piezo (one that needs a signal, not a beeper)

const unsigned long FLASH_US = 16667;
const unsigned long BEEP_FROM_US = 1000;
const unsigned long BEEP_US = 42000;
const unsigned long HALF_CYCLE_US = 500;

void setup() {
  pinMode(STEADY, OUTPUT);
  pinMode(FLASH, OUTPUT);
  pinMode(BUZZER, OUTPUT);
  digitalWrite(STEADY, HIGH);
}

void loop() {
  unsigned long start = micros();
  digitalWrite(FLASH, HIGH);
  while (true) {
    unsigned long now = micros() - start;
    if (now >= FLASH_US) digitalWrite(FLASH, LOW);
    if (now >= BEEP_FROM_US + BEEP_US) break;
    if (now >= BEEP_FROM_US) {
      digitalWrite(BUZZER, ((now - BEEP_FROM_US) / HALF_CYCLE_US) % 2 == 0 ? HIGH : LOW);
    }
  }
  digitalWrite(BUZZER, LOW);
  // Not exactly a second, so the flash falls at a different point of the
  // camera's frame each time.
  delay(950);
  delayMicroseconds(random(0, 8000));
}
