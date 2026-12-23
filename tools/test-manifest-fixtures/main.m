#import <Foundation/Foundation.h>
#import "RLVManifest.h"

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        if (argc != 2) return 64;
        NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
        if (!data) return 64;
        id manifest = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        return [RLVManifest validateManifest:manifest creationDate:NULL] ? 0 : 1;
    }
}
