#pragma once

#include <filesystem>

namespace relink_setup {

void StopInstalledClient(const std::filesystem::path& executable);
void RemoveTunnelRuntime(const std::filesystem::path& app,
                         const std::filesystem::path& engines,
                         const std::filesystem::path& tunnel);

}  // namespace relink_setup
