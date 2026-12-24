// Swaps the 1 MB icon pictures Xcode makes for iOS 17 and 18 for the flat ones of a few KB. The layers iOS 26 uses stay as they are.
// Runs on the Mac while building and is not part of the app. Usage: small_icons <Assets.car of the app> <Assets.car with the flat icons>
#import <Foundation/Foundation.h>
#import <dlfcn.h>

@interface NSObject (CoreUI)
- (id)initWithPath:(NSString *)path;
- (id)initWithPath:(NSString *)path forWriting:(BOOL)writing;
- (NSData *)keyFormatData;
- (void)enumerateKeysAndObjectsWithoutIgnoringUsingBlock:(void (^)(const uint16_t *key, NSData *data, BOOL *stop))block;
- (NSData *)assetForKey:(id)key;
- (BOOL)setAsset:(NSData *)data forKey:(id)key;
- (BOOL)writeToDiskAndCompact:(BOOL)compact;
@end

// Every picture starts with a header: "ISTC", then the size in pixels, and the file name from byte 40.
static NSString *nameOf(NSData *data) {
    if (data.length < 168 || memcmp(data.bytes, "ISTC", 4)) return nil;
    const uint32_t *size = (const uint32_t *)data.bytes + 3;
    if (size[0] != 1024 || size[1] != 1024) return nil;
    const char *name = (const char *)data.bytes + 40;
    return [[NSString alloc] initWithBytes:name length:strnlen(name, 128) encoding:NSUTF8StringEncoding];
}

// The key comes as pairs of attribute and value. In the file it is only the values, in the order the file's own list gives.
static NSData *stored(const uint16_t *key, NSData *format) {
    const uint32_t *order = (const uint32_t *)format.bytes;
    NSMutableData *out = [NSMutableData dataWithLength:order[2] * 2];
    for (uint32_t i = 0; i < order[2]; i++)
        for (const uint16_t *pair = key; pair[0]; pair += 2) if (pair[0] == order[3 + i]) ((uint16_t *)out.mutableBytes)[i] = pair[1];
    return out;
}

int main(int count, const char **arguments) { @autoreleasepool {
    if (count != 3 || !dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW)) return 1;
    NSObject *app = [[NSClassFromString(@"CUIMutableCommonAssetStorage") alloc] initWithPath:@(arguments[1]) forWriting:YES];
    NSObject *flat = [[NSClassFromString(@"CUICommonAssetStorage") alloc] initWithPath:@(arguments[2])];
    if (!app || !flat) return 2;

    NSMutableDictionary<NSString *, NSData *> *small = [NSMutableDictionary dictionary];
    [flat enumerateKeysAndObjectsWithoutIgnoringUsingBlock:^(const uint16_t *key, NSData *data, BOOL *stop) {
        NSString *name = nameOf(data);
        if (name) small[name] = [NSData dataWithBytes:data.bytes length:data.length];
    }];
    NSMutableDictionary<NSData *, NSString *> *big = [NSMutableDictionary dictionary];
    NSData *format = app.keyFormatData;
    [app enumerateKeysAndObjectsWithoutIgnoringUsingBlock:^(const uint16_t *key, NSData *data, BOOL *stop) {
        NSString *name = nameOf(data);
        if (name) big[stored(key, format)] = name;
    }];

    NSDictionary *looks = @{@"UIAppearanceAny": @"light", @"UIAppearanceDark": @"dark", @"ISAppearanceTintable": @"tinted"};
    int swapped = 0;
    // A second build without changes finds them already swapped.
    if (big.count && [[NSSet setWithArray:big.allValues] isSubsetOfSet:[NSSet setWithArray:small.allKeys]]) return 0;
    for (NSData *key in big) {
        // For example IconGreen1024x1024_UIAppearanceDark_6EF1….png
        NSArray<NSString *> *parts = [big[key] componentsSeparatedByString:@"_"];
        if (parts.count < 3 || ![parts[0] hasSuffix:@"1024x1024"] || !looks[parts[1]]) continue;
        NSData *data = small[[NSString stringWithFormat:@"%@-%@.png", [parts[0] substringToIndex:parts[0].length - 9], looks[parts[1]]]];
        if (!data || ![nameOf([app assetForKey:key]) isEqual:big[key]] || ![app setAsset:data forKey:key]) return 3;
        swapped++;
    }
    if (!swapped || ![app writeToDiskAndCompact:YES]) return 4;
    printf("%d icon pictures made small\n", swapped);
    return 0;
} }
