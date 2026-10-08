#include "USBControl.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdlib.h>

struct LRGBUSBDevice {
    IOUSBDeviceInterface182 **interface;
};

LRGBUSBDevice *LRGBUSBDeviceCreate(io_service_t usbDevice) {
    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    if (IOCreatePlugInInterfaceForService(usbDevice, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID,
                                          &plugIn, &score) != kIOReturnSuccess || plugIn == NULL) {
        return NULL;
    }
    IOUSBDeviceInterface182 **interface = NULL;
    HRESULT result = (*plugIn)->QueryInterface(plugIn, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID182),
                                               (LPVOID *)&interface);
    (*plugIn)->Release(plugIn);
    if (result != S_OK || interface == NULL) return NULL;

    LRGBUSBDevice *device = malloc(sizeof *device);
    if (device == NULL) {
        (*interface)->Release(interface);
        return NULL;
    }
    device->interface = interface;
    return device;
}

void LRGBUSBDeviceRelease(LRGBUSBDevice *device) {
    if (device == NULL) return;
    (*device->interface)->Release(device->interface);
    free(device);
}

static IOReturn classRequest(LRGBUSBDevice *device, UInt8 direction, UInt8 request, uint16_t value,
                             uint16_t index, void *data, uint16_t length, uint16_t *done) {
    IOUSBDevRequestTO r = {
        .bmRequestType = USBmakebmRequestType(direction, kUSBClass, kUSBInterface),
        .bRequest = request,
        .wValue = value,
        .wIndex = index,
        .wLength = length,
        .pData = data,
        .noDataTimeout = 1000,
        .completionTimeout = 1000,
    };
    IOReturn result = (*device->interface)->DeviceRequestTO(device->interface, &r);
    if (done != NULL) *done = (uint16_t)r.wLenDone;
    return result;
}

IOReturn LRGBUSBSetReport(LRGBUSBDevice *device, uint16_t interface, uint8_t type, uint8_t reportID,
                          const uint8_t *bytes, uint16_t length) {
    return classRequest(device, kUSBOut, 0x09 /* SET_REPORT */, (uint16_t)(type << 8 | reportID), interface,
                        (void *)bytes, length, NULL);
}

IOReturn LRGBUSBGetReport(LRGBUSBDevice *device, uint16_t interface, uint8_t type, uint8_t reportID,
                          uint8_t *bytes, uint16_t *length) {
    return classRequest(device, kUSBIn, 0x01 /* GET_REPORT */, (uint16_t)(type << 8 | reportID), interface,
                        bytes, *length, length);
}
