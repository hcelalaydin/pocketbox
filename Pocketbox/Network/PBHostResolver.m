#import <Foundation/Foundation.h>
#import <netdb.h>
#import <resolv.h>

#import "Pocketbox-Swift.h"

@interface PBHostResolver : NSObject <PBHostResolverReading>
@end

@implementation PBHostResolver

+ (NSArray<NSString *> *)currentServers {
    struct __res_state state = {0};
    if (res_ninit(&state) != 0) {
        return @[];
    }

    union res_sockaddr_union servers[MAXNS];
    int count = res_getservers(&state, servers, MAXNS);
    res_ndestroy(&state);

    NSMutableArray<NSString *> *result = [NSMutableArray array];
    for (int index = 0; index < count && index < MAXNS; index++) {
        const struct sockaddr *address = (const struct sockaddr *)&servers[index];
        if (address->sa_len == 0) {
            continue;
        }
        char host[NI_MAXHOST];
        if (getnameinfo(address, address->sa_len, host, sizeof(host), NULL, 0, NI_NUMERICHOST) == 0) {
            [result addObject:[NSString stringWithUTF8String:host]];
        }
    }
    return result;
}

@end
