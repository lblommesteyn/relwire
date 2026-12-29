// SPDX-License-Identifier: Apache-2.0
// Puts RelWire's two I2C pins on real wires, next to a real I2C target.
//
// The chip's RTL runs in a simulator on the computer (host/uno/run.py). Every
// tick it sends which wires the chip pulls low. This sketch does that on D2 and
// D3 and sends back the levels it reads there. Two jumpers join those pins to
// the ATmega328P's own I2C peripheral, run by the stock Arduino Wire library:
//
//     D2 -> A5 (SCL)      D3 -> A4 (SDA)
//
// Both sides only ever pull low, so swapped jumpers can do no damage.
#include <Wire.h>

static const byte ADDRESS = 0x53;
static volatile byte got[4], count = 0, asked = 0, reply = 0;

static void onReceive(int) {
  while (Wire.available()) {
    byte b = Wire.read();
    if (count < sizeof got) got[count] = b;
    count++;
  }
}
static void onRequest() { Wire.write(reply); asked++; }

// bit 0 pulls D2 low, bit 1 pulls D3 low; otherwise the pin floats.
// One register write, so both wires move together as the chip's pins do.
static void pull(byte m) {
  PORTD &= ~(_BV(PD2) | _BV(PD3));
  DDRD = (DDRD & ~(_BV(PD2) | _BV(PD3))) | ((m & 3) << PD2);
}

static byte next() { while (!Serial.available()) {} return Serial.read(); }
static byte hexByte() {
  char s[3] = {(char)next(), (char)next(), 0};
  return strtoul(s, 0, 16);
}

// '1' if each jumper joins the pins it should and nothing else is low
static char wiring() {
  Wire.end();
  pinMode(A4, INPUT_PULLUP);
  pinMode(A5, INPUT_PULLUP);
  bool ok = true;
  for (byte m = 0; m < 4; m++) {
    pull(m);
    delay(2);
    ok = ok && digitalRead(A5) == !(m & 1) && digitalRead(A4) == !(m & 2);
  }
  pull(0);
  return ok ? '1' : '0';
}

void setup() {
  pull(0);
  Serial.begin(115200);
  Serial.println(F("relwire-uno 1"));
}

void loop() {
  if (!Serial.available()) return;
  byte c = Serial.read();
  if (c >= 'A' && c <= 'D') {         // one tick: drive, settle, read
    pull(c - 'A');
    delayMicroseconds(30);
    Serial.write('a' + ((PIND >> PD2) & 3));
  } else if (c == 'w') {              // check the jumpers
    Serial.println(wiring());
  } else if (c == 's') {              // sXX: start a target that answers reads with XX
    reply = hexByte();
    count = asked = 0;
    pull(0);
    Wire.begin(ADDRESS);
    Wire.onReceive(onReceive);
    Wire.onRequest(onRequest);
    Serial.println(F("ok"));
  } else if (c == '?') {              // what the Wire library saw
    Serial.print(count);
    Serial.print(' ');
    Serial.print(asked);
    for (byte i = 0; i < count && i < sizeof got; i++) {
      Serial.print(' ');
      if (got[i] < 16) Serial.print('0');
      Serial.print(got[i], HEX);
    }
    Serial.println();
  }
}
