#!/bin/bash

set -e

read -p "Please input the new appname here: " newAppName

cmakeAppName="${newAppName// /_}"

# Windows, Android, macOS, iOS
dart run rename setAppName --targets 'windows,android,macos,ios' --value "$newAppName"

# Linux
dart run rename setAppName --targets 'linux' --value "$cmakeAppName"