#pragma once

#include <filesystem>

namespace relink_setup {

std::filesystem::path StageUpdate();
int ApplyUpdate(const wchar_t* parent, const wchar_t* digest,
                const wchar_t* size, bool english);

}  // namespace relink_setup
