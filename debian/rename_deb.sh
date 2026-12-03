#!/bin/bash
set -e

cd debian/packages

for f in opennote_*.deb; do
  if [ -f "$f" ]; then
    # 提取版本号：opennote_3.2.14_amd64.deb -> 3.2.14
    version=$(echo "$f" | sed -n 's/^opennote_\([^_]*\)_amd64\.deb$/\1/p')
    if [ -n "$version" ]; then
      new_name="OpenNote-v${version}-linux_amd64.deb"
      echo "Renaming: $f -> $new_name"
      mv "$f" "$new_name"
    else
      echo "Skipping: $f (no version match)"
    fi
  fi
done

echo "Deb files renamed successfully"
