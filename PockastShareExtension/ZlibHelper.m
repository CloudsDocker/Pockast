#import "ZlibHelper.h"
#import <zlib.h>

NSData *ZlibInflate(NSData *deflated, NSInteger uncompressedSize) {
    if (deflated.length == 0 || uncompressedSize <= 0) return nil;

    NSMutableData *output = [NSMutableData dataWithLength:(NSUInteger)uncompressedSize];
    if (!output) return nil;

    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    stream.next_in  = (Bytef *)deflated.bytes;
    stream.avail_in = (uInt)deflated.length;
    stream.next_out  = (Bytef *)output.mutableBytes;
    stream.avail_out = (uInt)uncompressedSize;

    // -MAX_WBITS: raw deflate, no zlib header or Adler-32 trailer
    if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) return nil;

    int result = inflate(&stream, Z_FINISH);
    inflateEnd(&stream);

    if (result != Z_STREAM_END && result != Z_OK) return nil;
    output.length = stream.total_out;
    return [output copy];
}
