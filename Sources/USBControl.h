#pragma once

#include <IOKit/IOKitLib.h>
#include <stdint.h>

/// A USB device's default control pipe (IOUSBLib). Control requests need no device
/// open, so unlike IOHIDDeviceOpen on an interface that also carries a keyboard
/// collection, they need no Input Monitoring permission.
typedef struct LRGBUSBDevice LRGBUSBDevice;

LRGBUSBDevice *LRGBUSBDeviceCreate(io_service_t usbDevice);
void LRGBUSBDeviceRelease(LRGBUSBDevice *device);

/// HID class SET_REPORT / GET_REPORT to `interface`; `type` 3 is a feature report.
/// With report IDs, `bytes` starts with the report ID, as on the wire.
IOReturn LRGBUSBSetReport(LRGBUSBDevice *device, uint16_t interface, uint8_t type, uint8_t reportID,
                          const uint8_t *bytes, uint16_t length);
IOReturn LRGBUSBGetReport(LRGBUSBDevice *device, uint16_t interface, uint8_t type, uint8_t reportID,
                          uint8_t *bytes, uint16_t *length);
