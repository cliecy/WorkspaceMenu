#ifndef front_header_h
#define front_header_h

#import <ApplicationServices/ApplicationServices.h>
#import <unistd.h>

// WorkspaceMenu: public calls of Processes.h, deprecated and hidden from Swift. See OwnFront.swift.
// Brings our own app to the front as if the user had asked for it, with its front window only. False if macOS can't.
static inline bool bringOwnAppToFrontAsUser(void) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    ProcessSerialNumber process = {0, kNoProcess};
    return GetProcessForPID(getpid(), &process) == noErr
        && SetFrontProcessWithOptions(&process, kSetFrontProcessCausedByUser | kSetFrontProcessFrontWindowOnly) == noErr;
#pragma clang diagnostic pop
}

#endif
