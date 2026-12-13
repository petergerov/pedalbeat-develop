#!/bin/bash
# Runs a Ruby script with fastlane's gems (spaceship), as installed by Homebrew.
GEM_HOME="${HOME}/.local/share/fastlane/4.0.0" GEM_PATH="${HOME}/.local/share/fastlane/4.0.0:$(brew --prefix fastlane)/libexec" \
  exec /opt/homebrew/opt/ruby/bin/ruby "$@"
