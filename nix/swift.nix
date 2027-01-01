# swift.org's toolchain, since the Swift in nixpkgs fails on `@Observable`. The package has its `swiftc` and the
# clang that goes with it.
#
# `swiftc` compiles for iOS with the SDK it is given. Without one it compiles for this machine, against `linux/`,
# which stands in for the headers and libraries another Linux has in /usr.
{
  stdenv,
  fetchurl,
  runCommand,
  autoPatchelfHook,
  curl,
  libuuid,
  libxml2_13,
  ncurses,
  sqlite,
  zlib,
}:
let
  version = "6.4.2";
  inherit (stdenv.cc) cc libc bintools;

  toolchain = stdenv.mkDerivation {
    pname = "swift-toolchain";
    inherit version;

    src = fetchurl {
      url = "https://download.swift.org/swift-${version}-release/ubuntu2404/swift-${version}-RELEASE/swift-${version}-RELEASE-ubuntu24.04.tar.gz";
      hash = "sha256-Lp6+wECtRZ3Ymm0JOgLYMUk5E1EEhQ+uTVwPF0+zuow=";
    };

    nativeBuildInputs = [ autoPatchelfHook ];
    buildInputs = [
      curl
      libuuid
      libxml2_13
      ncurses
      sqlite
      cc.lib
      zlib
    ];

    dontConfigure = true;
    dontBuild = true;
    dontStrip = true;

    # Without the debugger, which wants a Python of its own, and what only static Linux programs need.
    installPhase = ''
      runHook preInstall
      rm -rf usr/bin/{lldb*,repl_swift} usr/lib/{liblldb*,swift_static} usr/local
      cp -r usr $out
      runHook postInstall
    '';
  };
in
runCommand "swift-${version}" { } ''
  mkdir -p $out/bin $out/linux/usr/{include,lib/gcc}
  ln -s ${toolchain}/bin/{clang,clang++,llvm-ar} $out/bin/
  ln -s ${toolchain}/lib $out/lib

  lib=$out/linux/usr/lib
  ln -s ${libc.dev}/include/* ${cc}/include/c++ $out/linux/usr/include/
  ln -s ${libc}/lib/* ${cc.lib}/lib/lib{stdc++,gcc_s}* $lib/
  ln -s ${cc}/lib/gcc/* $lib/gcc/
  ln -s ${toolchain}/lib/swift $lib/swift
  ln -s usr/lib $out/linux/lib
  ln -s usr/lib $out/linux/lib64
  # These two are texts that name the libraries by their whole path, which a linker looks for inside `linux/`.
  for script in libc.so libm.so; do
    rm $lib/$script
    sed 's|${libc}/lib/||g' ${libc}/lib/$script > $lib/$script
  done

  cat > $out/bin/swiftc <<EOF
  #!${stdenv.shell}
  for arg in "\$@"; do
    [ "\$arg" != -sdk ] || exec ${toolchain}/bin/swiftc "\$@"
  done
  exec ${toolchain}/bin/swiftc -sdk $out/linux "\$@" \
    -Xclang-linker -Wl,--dynamic-linker=${bintools.dynamicLinker},-rpath,${cc.lib}/lib:${toolchain}/lib/swift/linux
  EOF
  chmod +x $out/bin/swiftc
''
