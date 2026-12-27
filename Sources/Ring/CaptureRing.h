#pragma once
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct CaptureRing CaptureRing;
typedef struct AUHALInputBridge AUHALInputBridge;
typedef struct {
    uint64_t sequence;
    AudioTimeStamp time;
    uint32_t frames;
} RingPacket;

enum {
    ring_frame_capacity = 16384,
    ring_slot_count = 2048,
    ring_default_frame_capacity = 262144,
    ring_max_packet_capacity = 8192,
    ring_max_total_frames = 524288
};

CaptureRing *ring_create(uint32_t planes, uint32_t bytesPerFrame, uint32_t channelsPerPlane);
CaptureRing *ring_create_with_capacity(uint32_t planes, uint32_t bytesPerFrame,
                                       uint32_t channelsPerPlane, uint32_t packetCapacity,
                                       uint32_t frameCapacity);
void ring_destroy(CaptureRing *ring);
void ring_write(CaptureRing *ring, const AudioBufferList *audio, uint32_t frames,
                const AudioTimeStamp *time, uint64_t callbackStart);
OSStatus ring_install_io(AudioObjectID device, CaptureRing *ring, AudioDeviceIOProcID *io);
void ring_reject(CaptureRing *ring, uint32_t frames);
bool ring_read(CaptureRing *ring, AudioBufferList *dest, RingPacket *packet);
uint64_t ring_unread_frames(const CaptureRing *ring);
uint64_t ring_drops(const CaptureRing *ring);
double ring_occupancy(const CaptureRing *ring);
uint64_t ring_max_ticks(const CaptureRing *ring);
bool ring_invalid_layout(const CaptureRing *ring);
uint32_t ring_packet_capacity(const CaptureRing *ring);
uint32_t ring_total_frame_capacity(const CaptureRing *ring);
uint64_t ring_next_sequence(const CaptureRing *ring);

AUHALInputBridge *auhal_bridge_create(AudioUnit unit, CaptureRing *ring,
                                      uint32_t planes, uint32_t bytesPerFrame,
                                      uint32_t channelsPerPlane, uint32_t maxFrames);
OSStatus auhal_bridge_install(AUHALInputBridge *bridge);
void auhal_bridge_uninstall(AUHALInputBridge *bridge);
void auhal_bridge_destroy(AUHALInputBridge *bridge);
OSStatus auhal_bridge_last_error(const AUHALInputBridge *bridge);
uint64_t auhal_bridge_error_count(const AUHALInputBridge *bridge);
uint64_t auhal_bridge_callback_count(const AUHALInputBridge *bridge);
