//
//  PBRuntime.h
//  Pocketbox
//
//  Thin Objective-C facade over the ios-linuxkit user-mode Linux kernel.
//  Swift only ever sees this header: no kernel types leak out, so the rest of
//  the app can be written in safe Swift while every call into the guest
//  kernel goes through one audited place.
//
//  SPDX-License-Identifier: GPL-3.0-or-later
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class PBTerminalChannel;

/// Receives output from a guest pseudo terminal. Always called on the main thread.
@protocol PBTerminalChannelDelegate <NSObject>
- (void)channel:(PBTerminalChannel *)channel didReceiveOutput:(NSData *)data;
- (void)channel:(PBTerminalChannel *)channel processDidExitWithCode:(int)code;
@end

/// One guest pseudo terminal plus the process that was started on it.
@interface PBTerminalChannel : NSObject
@property (readonly) int pid;
@property (readonly) int ptyNumber;
@property (readonly) BOOL exited;
@property (readonly) int exitCode;
/// Setting a delegate replays output that arrived while there was none.
@property (nullable, weak, nonatomic) id<PBTerminalChannelDelegate> delegate;

- (void)sendInput:(NSData *)data;
- (void)resizeToColumns:(int)columns rows:(int)rows;
/// Sends a signal to the process group in the foreground of this terminal.
- (void)signalForeground:(int)signal;
/// Hangs up the terminal (SIGHUP to its session) and releases it.
- (void)close;
@end

@interface PBGuestProcess : NSObject
@property (readonly) int pid;
@property (readonly) int parentPid;
@property (readonly, copy) NSString *name;
@property (readonly) BOOL zombie;
@end

@interface PBListeningSocket : NSObject
@property (readonly) int port;
@property (readonly, copy) NSString *address;
@property (readonly) BOOL ipv6;
/// True when bound to 0.0.0.0 / :: (reachable from the local network).
@property (readonly) BOOL allInterfaces;
@end

typedef NS_ENUM(NSInteger, PBRuntimeErrorCode) {
    PBRuntimeErrorBootFailed = 1,
    PBRuntimeErrorNotBooted = 2,
    PBRuntimeErrorSpawnFailed = 3,
    PBRuntimeErrorImportFailed = 4,
    PBRuntimeErrorExportFailed = 5,
    PBRuntimeErrorGuestIO = 6,
};

FOUNDATION_EXPORT NSErrorDomain const PBRuntimeErrorDomain;

@interface PBBootConfiguration : NSObject
/// Directory created by importRootArchive (contains data/ and meta.db).
@property (copy) NSURL *rootDirectory;
/// Host directory mounted read-write into the guest (visible in the Files app).
@property (nullable, copy) NSURL *projectsDirectory;
@property (copy) NSString *projectsMountPoint;
/// Extra host directories mounted read-write into the guest: guest path -> host URL.
@property (copy) NSDictionary<NSString *, NSURL *> *extraMounts;
@property (copy) NSString *hostname;
@property (copy) NSString *versionString;
/// Guest path -> contents written before init starts (parents are created).
@property (copy) NSDictionary<NSString *, NSData *> *files;
/// Guest path -> octal mode for entries in `files` (default 0644).
@property (copy) NSDictionary<NSString *, NSNumber *> *fileModes;
@property (copy) NSArray<NSString *> *firstProcessCommand;
@end

@interface PBRuntime : NSObject

+ (instancetype)shared;

@property (readonly) BOOL booted;
@property (readonly, nullable) NSDate *bootDate;
/// True after a successful boot if the replacement was committed or none was needed.
@property (readonly) BOOL rootSwapCommitted;
/// Set if the host Projects folder could not be mounted. Read after a successful boot.
@property (readonly, copy, nullable) NSString *projectsMountWarning;
/// Console output (init and kernel messages). Main thread only.
@property (readonly) NSString *consoleLog;

/// Recovers an interrupted root replacement and removes abandoned imports before boot.
- (BOOL)recoverRootDirectory:(NSURL *)directory error:(NSError **)error;

/// Unpacks a tar.gz root filesystem into `directory` (fakefs layout). Call before boot.
- (BOOL)importRootArchive:(NSURL *)archive
              toDirectory:(NSURL *)directory
                 progress:(nullable void (^)(double fraction, NSString *message))progress
                    error:(NSError **)error;

/// Packs a root filesystem into a new staging archive. Runs on the caller's thread.
- (BOOL)exportRootDirectory:(NSURL *)directory
                  toArchive:(NSURL *)archive
                   progress:(nullable void (^)(double fraction, NSString *message))progress
                      error:(NSError **)error;

/// Boots the kernel once per process. Must be called off the main thread.
- (BOOL)bootWithConfiguration:(PBBootConfiguration *)configuration error:(NSError **)error;

/// Starts `argv` on a new pseudo terminal as a child of init.
- (nullable PBTerminalChannel *)spawn:(NSArray<NSString *> *)argv
                          environment:(NSArray<NSString *> *)environment
                              columns:(int)columns
                                 rows:(int)rows
                                error:(NSError **)error;

/// Writes a file inside the guest (through the kernel, so fakefs metadata stays consistent).
- (BOOL)writeGuestFile:(NSString *)path contents:(NSData *)contents mode:(int)mode error:(NSError **)error;

/// Writes /etc/hostname and changes the name reported by the running kernel.
- (BOOL)applyHostname:(NSString *)hostname error:(NSError **)error;

/// Rewrites /etc/resolv.conf from the host's current DNS servers.
- (void)refreshDNS;

- (NSArray<PBGuestProcess *> *)processes;
- (BOOL)sendSignal:(int)signal toPid:(int)pid;

/// TCP sockets in LISTEN state owned by this app (guest sockets are host sockets).
+ (NSArray<PBListeningSocket *> *)listeningSockets;

/// IPv4 default gateway of the host, if the routing table is readable.
+ (nullable NSString *)defaultGatewayIPv4;

+ (uint64_t)hostMemoryFootprint;
+ (uint64_t)hostMemoryAvailable;
/// Message recorded when the kernel died during the previous launch, if any.
+ (nullable NSString *)lastFatalMessage;
+ (void)clearLastFatalMessage;

@end

NS_ASSUME_NONNULL_END
