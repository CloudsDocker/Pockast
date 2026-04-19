#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Inflate raw DEFLATE-compressed bytes (ZIP compression method 8).
/// uncompressedSize must match the value stored in the ZIP local file header.
/// Returns nil on failure.
NSData * _Nullable ZlibInflate(NSData *deflated, NSInteger uncompressedSize);

NS_ASSUME_NONNULL_END
