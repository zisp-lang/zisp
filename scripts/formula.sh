#!/usr/bin/env bash
# Usage: scripts/formula.sh <owner/repo> <tag> [checksum-dir]
#
# Prints the Homebrew formula for the release <tag> of <owner/repo>. The
# sha256 of each archive comes from its .sha256 file in [checksum-dir], or
# from the release itself when no directory is given.
set -euo pipefail

if [ $# -lt 2 ] || [ $# -gt 3 ]; then
  echo "usage: $0 <owner/repo> <tag> [checksum-dir]" >&2
  exit 2
fi

repo=$1
tag=$2
checksum_dir=${3:-}
releases="https://github.com/$repo/releases/download/$tag"

checksum() {
  local archive="zisp-$tag-$1.tar.gz"
  local line
  if [ -n "$checksum_dir" ]; then
    line=$(cat "$checksum_dir/$archive.sha256")
  else
    line=$(curl -fsSL "$releases/$archive.sha256")
  fi
  local sum=${line%% *}
  if ! [[ $sum =~ ^[0-9a-f]{64}$ ]]; then
    echo "no sha256 for $archive" >&2
    exit 1
  fi
  echo "$sum"
}

sum_aarch64_macos=$(checksum aarch64-macos)
sum_x86_64_macos=$(checksum x86_64-macos)
sum_aarch64_linux=$(checksum aarch64-linux)
sum_x86_64_linux=$(checksum x86_64-linux)

release() {
  cat <<EOF
      url "$releases/zisp-$tag-$1.tar.gz"
      sha256 "$2"
EOF
}

cat <<EOF
class Zisp < Formula
  desc "Common Lisp implementation written in Zig"
  homepage "https://zisp.org"
  license "MIT"

  head do
    url "https://github.com/$repo.git", branch: "main"
    depends_on "zig" => :build
  end

  on_macos do
    on_arm do
$(release aarch64-macos "$sum_aarch64_macos")
    end
    on_intel do
$(release x86_64-macos "$sum_x86_64_macos")
    end
  end

  on_linux do
    on_arm do
$(release aarch64-linux "$sum_aarch64_linux")
    end
    on_intel do
$(release x86_64-linux "$sum_x86_64_linux")
    end
  end

  def install
    if build.head?
      system "zig", "build", "-Doptimize=ReleaseFast", "--prefix", prefix
    else
      bin.install "zisp"
    end
  end

  test do
    assert_equal "3", shell_output("#{bin}/zisp --batch --quiet --eval '(+ 1 2)'").strip
  end
end
EOF
