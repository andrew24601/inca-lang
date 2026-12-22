// Inca does not come with libwebp yet, so WebP images can be read, which
// macOS does itself, but not written.
#include "native_webp.hpp"

namespace doof_image {

bool encodeWebP(
    const std::vector<uint8_t>&, int32_t, int32_t, double, bool, std::shared_ptr<std::vector<uint8_t>>&, std::string& error
) {
    error = "Writing WebP images is not supported yet";
    return false;
}

}  // namespace doof_image
