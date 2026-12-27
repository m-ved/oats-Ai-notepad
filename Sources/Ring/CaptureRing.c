#include "CaptureRing.h"
#include <mach/mach_time.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2, "Real-time counters require lock-free atomics");

typedef struct {
    RingPacket packet;
    uint32_t frameOffset;
} RingSlot;

struct CaptureRing {
    _Atomic uint64_t readPackets, writtenPackets;
    _Atomic uint64_t readFrames, writtenFrames;
    _Atomic uint64_t dropped, maxTicks;
    _Atomic bool invalidLayout;
    _Atomic uint64_t nextSequence; // single producer
    uint32_t planes, stride, channelsPerPlane;
    uint32_t packetCapacity, frameCapacity;
    RingSlot *packets;
    unsigned char *storage;
};

CaptureRing *ring_create_with_capacity(uint32_t planes, uint32_t stride, uint32_t channels,
                                       uint32_t packetCapacity, uint32_t frameCapacity) {
    if (!planes || !stride || !channels || planes > 32 || stride > 128 ||
        planes * stride > 128 || !packetCapacity || packetCapacity > ring_max_packet_capacity ||
        !frameCapacity || frameCapacity > ring_max_total_frames) {
        return NULL;
    }
    size_t storageSize = (size_t)planes * stride * frameCapacity;
    if (storageSize > 32u * 1024u * 1024u) return NULL;
    size_t packetsOffset = (sizeof(CaptureRing) + 15u) & ~(size_t)15u;
    size_t packetsSize = (size_t)packetCapacity * sizeof(RingSlot);
    size_t storageOffset = (packetsOffset + packetsSize + 15u) & ~(size_t)15u;
    size_t totalSize = storageOffset + storageSize;
    CaptureRing *ring = calloc(1, totalSize);
    if (ring) {
        ring->planes = planes;
        ring->stride = stride;
        ring->channelsPerPlane = channels;
        ring->packetCapacity = packetCapacity;
        ring->frameCapacity = frameCapacity;
        ring->packets = (RingSlot *)((unsigned char *)ring + packetsOffset);
        ring->storage = (unsigned char *)ring + storageOffset;
        // Fault pages in off the producer thread.
        volatile unsigned char *memory = (volatile unsigned char *)ring;
        for (size_t i = packetsOffset; i < totalSize; i += 4096) memory[i] = 0;
        if (totalSize > packetsOffset) memory[totalSize - 1] = 0;
    }
    return ring;
}

CaptureRing *ring_create(uint32_t planes, uint32_t stride, uint32_t channels) {
    return ring_create_with_capacity(planes, stride, channels, ring_slot_count,
                                     ring_default_frame_capacity);
}

void ring_destroy(CaptureRing *ring) { free(ring); }

static inline unsigned char *plane_base(const CaptureRing *ring, uint32_t index) {
    return ring->storage + (size_t)index * ring->frameCapacity * ring->stride;
}

void ring_write(CaptureRing *ring, const AudioBufferList *audio, uint32_t frames,
                const AudioTimeStamp *time, uint64_t callbackStart) {
    size_t bytes = (size_t)frames * ring->stride;
    bool valid = time && audio && audio->mNumberBuffers == ring->planes;
    for (uint32_t i = 0; valid && i < ring->planes; i++) {
        const AudioBuffer *buffer = &audio->mBuffers[i];
        valid = buffer->mData && buffer->mNumberChannels == ring->channelsPerPlane &&
                buffer->mDataByteSize >= bytes;
    }
    if (valid && frames == 0) {
        uint64_t elapsed = mach_absolute_time() - callbackStart;
        if (elapsed > atomic_load_explicit(&ring->maxTicks, memory_order_relaxed))
            atomic_store_explicit(&ring->maxTicks, elapsed, memory_order_relaxed);
        return;
    }
    uint64_t sequence = atomic_load_explicit(&ring->nextSequence, memory_order_relaxed);
    atomic_store_explicit(&ring->nextSequence, sequence + 1, memory_order_release);
    uint64_t pHead = atomic_load_explicit(&ring->writtenPackets, memory_order_relaxed);
    uint64_t fHead = atomic_load_explicit(&ring->writtenFrames, memory_order_relaxed);
    // Acquire readPackets before readFrames (consumer releases readFrames before readPackets).
    uint64_t pTail = atomic_load_explicit(&ring->readPackets, memory_order_acquire);
    uint64_t fTail = atomic_load_explicit(&ring->readFrames, memory_order_acquire);
    if (!valid) atomic_store_explicit(&ring->invalidLayout, true, memory_order_relaxed);
    bool fitsPacket = (pHead - pTail) < ring->packetCapacity;
    bool fitsFrames = frames <= ring_frame_capacity && frames <= ring->frameCapacity &&
                      (fHead - fTail) + frames <= ring->frameCapacity;
    if (!valid || !fitsPacket || !fitsFrames) {
        atomic_fetch_add_explicit(&ring->dropped, frames, memory_order_relaxed);
    } else {
        uint32_t start = (uint32_t)(fHead % ring->frameCapacity);
        uint32_t first = ring->frameCapacity - start;
        for (uint32_t i = 0; i < ring->planes; i++) {
            unsigned char *base = plane_base(ring, i);
            const unsigned char *src = (const unsigned char *)audio->mBuffers[i].mData;
            if (first >= frames) {
                memcpy(base + (size_t)start * ring->stride, src, bytes);
            } else {
                size_t firstBytes = (size_t)first * ring->stride;
                memcpy(base + (size_t)start * ring->stride, src, firstBytes);
                memcpy(base, src + firstBytes, bytes - firstBytes);
            }
        }
        ring->packets[pHead % ring->packetCapacity] = (RingSlot){
            .packet = (RingPacket){sequence, *time, frames},
            .frameOffset = start
        };
        atomic_store_explicit(&ring->writtenFrames, fHead + frames, memory_order_relaxed);
        atomic_store_explicit(&ring->writtenPackets, pHead + 1, memory_order_release);
    }
    uint64_t elapsed = mach_absolute_time() - callbackStart;
    if (elapsed > atomic_load_explicit(&ring->maxTicks, memory_order_relaxed))
        atomic_store_explicit(&ring->maxTicks, elapsed, memory_order_relaxed);
}

static OSStatus ring_io(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
                        const AudioTimeStamp *inputTime, AudioBufferList *output,
                        const AudioTimeStamp *outputTime, void *context) {
    (void)device; (void)now; (void)output; (void)outputTime;
    uint64_t start = mach_absolute_time();
    CaptureRing *ring = context;
    uint32_t frames = input && input->mNumberBuffers ? input->mBuffers[0].mDataByteSize / ring->stride : 0;
    ring_write(ring, input, frames, inputTime, start);
    return noErr;
}

OSStatus ring_install_io(AudioObjectID device, CaptureRing *ring, AudioDeviceIOProcID *io) {
    return AudioDeviceCreateIOProcID(device, ring_io, ring, io);
}

void ring_reject(CaptureRing *ring, uint32_t frames) {
    uint64_t seq = atomic_load_explicit(&ring->nextSequence, memory_order_relaxed);
    atomic_store_explicit(&ring->nextSequence, seq + 1, memory_order_release);
    atomic_fetch_add_explicit(&ring->dropped, frames, memory_order_relaxed);
    atomic_store_explicit(&ring->invalidLayout, true, memory_order_relaxed);
}

bool ring_read(CaptureRing *ring, AudioBufferList *dest, RingPacket *packet) {
    uint64_t pTail = atomic_load_explicit(&ring->readPackets, memory_order_relaxed);
    if (pTail == atomic_load_explicit(&ring->writtenPackets, memory_order_acquire)) return false;
    if (!packet || !dest || dest->mNumberBuffers != ring->planes) return false;
    RingSlot slot = ring->packets[pTail % ring->packetCapacity];
    uint32_t frames = slot.packet.frames;
    size_t bytes = (size_t)frames * ring->stride;
    for (uint32_t i = 0; i < ring->planes; i++) {
        const AudioBuffer *buffer = &dest->mBuffers[i];
        if (!buffer->mData || buffer->mNumberChannels != ring->channelsPerPlane ||
            buffer->mDataByteSize < bytes) return false;
    }
    uint32_t start = slot.frameOffset;
    uint32_t first = ring->frameCapacity - start;
    for (uint32_t i = 0; i < ring->planes; i++) {
        const unsigned char *base = plane_base(ring, i);
        unsigned char *dst = (unsigned char *)dest->mBuffers[i].mData;
        if (first >= frames) {
            memcpy(dst, base + (size_t)start * ring->stride, bytes);
        } else {
            size_t firstBytes = (size_t)first * ring->stride;
            memcpy(dst, base + (size_t)start * ring->stride, firstBytes);
            memcpy(dst + firstBytes, base, bytes - firstBytes);
        }
    }
    *packet = slot.packet;
    uint64_t fTail = atomic_load_explicit(&ring->readFrames, memory_order_relaxed);
    atomic_store_explicit(&ring->readFrames, fTail + frames, memory_order_release);
    atomic_store_explicit(&ring->readPackets, pTail + 1, memory_order_release);
    return true;
}

// Used on the serial lifecycle worker after the producer has stopped.
uint64_t ring_unread_frames(const CaptureRing *ring) {
    return atomic_load_explicit(&ring->writtenFrames, memory_order_acquire)
         - atomic_load_explicit(&ring->readFrames, memory_order_acquire);
}

uint64_t ring_drops(const CaptureRing *ring) { return atomic_load(&ring->dropped); }
uint64_t ring_max_ticks(const CaptureRing *ring) { return atomic_load(&ring->maxTicks); }
bool ring_invalid_layout(const CaptureRing *ring) { return atomic_load(&ring->invalidLayout); }
uint32_t ring_packet_capacity(const CaptureRing *ring) { return ring->packetCapacity; }
uint32_t ring_total_frame_capacity(const CaptureRing *ring) { return ring->frameCapacity; }
uint64_t ring_next_sequence(const CaptureRing *ring) {
    return atomic_load_explicit(&ring->nextSequence, memory_order_acquire);
}

struct AUHALInputBridge {
    AudioUnit unit;
    CaptureRing *ring;
    uint32_t planes;
    uint32_t stride;
    uint32_t channelsPerPlane;
    uint32_t maxFrames;
    size_t planeBytes;
    _Atomic int32_t lastError;
    _Atomic uint64_t errorCount;
    _Atomic uint64_t callbackCount;
    AudioBufferList *abl;
    unsigned char *scratch;
};

static OSStatus auhal_input_callback(void *inRefCon,
                                     AudioUnitRenderActionFlags *ioActionFlags,
                                     const AudioTimeStamp *inTimeStamp,
                                     UInt32 inBusNumber,
                                     UInt32 inNumberFrames,
                                     AudioBufferList *ioData) {
    (void)ioData;
    uint64_t start = mach_absolute_time();
    AUHALInputBridge *bridge = (AUHALInputBridge *)inRefCon;
    if (!bridge || !bridge->unit || !bridge->ring) return noErr;
    atomic_fetch_add_explicit(&bridge->callbackCount, 1, memory_order_relaxed);
    if (inNumberFrames == 0) {
        bridge->abl->mNumberBuffers = bridge->planes;
        for (uint32_t i = 0; i < bridge->planes; i++) {
            bridge->abl->mBuffers[i].mNumberChannels = bridge->channelsPerPlane;
            bridge->abl->mBuffers[i].mDataByteSize = 0;
            bridge->abl->mBuffers[i].mData = bridge->scratch + (size_t)i * bridge->planeBytes;
        }
        ring_write(bridge->ring, bridge->abl, 0, inTimeStamp, start);
        return noErr;
    }
    if (inNumberFrames > bridge->maxFrames) {
        ring_reject(bridge->ring, inNumberFrames);
        return noErr;
    }
    uint32_t byteSize = inNumberFrames * bridge->stride;
    bridge->abl->mNumberBuffers = bridge->planes;
    for (uint32_t i = 0; i < bridge->planes; i++) {
        bridge->abl->mBuffers[i].mNumberChannels = bridge->channelsPerPlane;
        bridge->abl->mBuffers[i].mDataByteSize = byteSize;
        bridge->abl->mBuffers[i].mData = bridge->scratch + (size_t)i * bridge->planeBytes;
    }
    OSStatus status = AudioUnitRender(bridge->unit, ioActionFlags, inTimeStamp,
                                      inBusNumber, inNumberFrames, bridge->abl);
    if (status != noErr) {
        atomic_store_explicit(&bridge->lastError, status, memory_order_relaxed);
        atomic_fetch_add_explicit(&bridge->errorCount, 1, memory_order_release);
        return status;
    }
    ring_write(bridge->ring, bridge->abl, inNumberFrames, inTimeStamp, start);
    return noErr;
}

AUHALInputBridge *auhal_bridge_create(AudioUnit unit, CaptureRing *ring,
                                      uint32_t planes, uint32_t bytesPerFrame,
                                      uint32_t channelsPerPlane, uint32_t maxFrames) {
    if (!unit || !ring || !planes || planes > 32 || !bytesPerFrame || bytesPerFrame > 128 ||
        planes * bytesPerFrame > 128 || !channelsPerPlane || !maxFrames ||
        maxFrames > ring_frame_capacity) {
        return NULL;
    }
    size_t planeBytes = (size_t)maxFrames * bytesPerFrame;
    size_t scratchSize = (size_t)planes * planeBytes;
    if (scratchSize > 8u * 1024u * 1024u) return NULL;
    size_t ablOffset = (sizeof(AUHALInputBridge) + 15u) & ~(size_t)15u;
    size_t ablSize = offsetof(AudioBufferList, mBuffers) + (size_t)planes * sizeof(AudioBuffer);
    size_t scratchOffset = (ablOffset + ablSize + 15u) & ~(size_t)15u;
    size_t totalSize = scratchOffset + scratchSize;
    AUHALInputBridge *bridge = calloc(1, totalSize);
    if (!bridge) return NULL;
    bridge->unit = unit;
    bridge->ring = ring;
    bridge->planes = planes;
    bridge->stride = bytesPerFrame;
    bridge->channelsPerPlane = channelsPerPlane;
    bridge->maxFrames = maxFrames;
    bridge->planeBytes = planeBytes;
    bridge->abl = (AudioBufferList *)((unsigned char *)bridge + ablOffset);
    bridge->scratch = (unsigned char *)bridge + scratchOffset;
    // Fault pages in off the real-time audio thread.
    volatile unsigned char *memory = (volatile unsigned char *)bridge;
    for (size_t i = ablOffset; i < totalSize; i += 4096) memory[i] = 0;
    if (totalSize > ablOffset) memory[totalSize - 1] = 0;
    return bridge;
}

OSStatus auhal_bridge_install(AUHALInputBridge *bridge) {
    if (!bridge || !bridge->unit) return kAudioUnitErr_InvalidParameter;
    AURenderCallbackStruct callback = {
        .inputProc = auhal_input_callback,
        .inputProcRefCon = bridge
    };
    return AudioUnitSetProperty(bridge->unit, kAudioOutputUnitProperty_SetInputCallback,
                                kAudioUnitScope_Global, 0, &callback, sizeof(callback));
}

void auhal_bridge_uninstall(AUHALInputBridge *bridge) {
    if (!bridge || !bridge->unit) return;
    AURenderCallbackStruct callback = { .inputProc = NULL, .inputProcRefCon = NULL };
    AudioUnitSetProperty(bridge->unit, kAudioOutputUnitProperty_SetInputCallback,
                         kAudioUnitScope_Global, 0, &callback, sizeof(callback));
}

void auhal_bridge_destroy(AUHALInputBridge *bridge) { free(bridge); }

OSStatus auhal_bridge_last_error(const AUHALInputBridge *bridge) {
    return bridge ? atomic_load_explicit(&bridge->lastError, memory_order_relaxed) : noErr;
}

uint64_t auhal_bridge_error_count(const AUHALInputBridge *bridge) {
    return bridge ? atomic_load_explicit(&bridge->errorCount, memory_order_acquire) : 0;
}

uint64_t auhal_bridge_callback_count(const AUHALInputBridge *bridge) {
    return bridge ? atomic_load_explicit(&bridge->callbackCount, memory_order_relaxed) : 0;
}

double ring_occupancy(const CaptureRing *ring) {
    uint64_t pTail = atomic_load_explicit(&ring->readPackets, memory_order_relaxed);
    uint64_t pHead = atomic_load_explicit(&ring->writtenPackets, memory_order_acquire);
    uint64_t fTail = atomic_load_explicit(&ring->readFrames, memory_order_relaxed);
    uint64_t fHead = atomic_load_explicit(&ring->writtenFrames, memory_order_acquire);
    uint64_t pUsed = pHead > pTail ? pHead - pTail : 0;
    uint64_t fUsed = fHead > fTail ? fHead - fTail : 0;
    if (pUsed > ring->packetCapacity) pUsed = ring->packetCapacity;
    if (fUsed > ring->frameCapacity) fUsed = ring->frameCapacity;
    double pFrac = (double)pUsed / ring->packetCapacity;
    double fFrac = (double)fUsed / ring->frameCapacity;
    return pFrac > fFrac ? pFrac : fFrac;
}
