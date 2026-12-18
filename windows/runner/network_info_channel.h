#ifndef RUNNER_NETWORK_INFO_CHANNEL_H_
#define RUNNER_NETWORK_INFO_CHANNEL_H_

#include <flutter/binary_messenger.h>

// Registers the "io.amethystecos/network_info" method channel.
void RegisterNetworkInfoChannel(flutter::BinaryMessenger* messenger);

#endif  // RUNNER_NETWORK_INFO_CHANNEL_H_
