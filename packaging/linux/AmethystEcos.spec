Name:           AmethystEcos
Version:        1.0.0
Release:        1.fc45
Summary:        Local-first device ecosystem for your Wi-Fi network
License:        MIT
URL:            https://github.com/amethystecos/amethystecos
Source0:        AmethystEcos
BuildArch:      x86_64
Requires:       gtk3
Requires:       libsecret
Requires:       glib2
Recommends:     NetworkManager
Recommends:     oo7-daemon
Recommends:     gnome-keyring

# Libraries shipped inside /opt/amethystecos/lib are not system packages.
%global __requires_exclude ^(libflutter_linux_gtk\.so|libflutter_secure_storage_linux_plugin\.so|libapp\.so|libsqlite3\.so|libdartjni\.so).*$

%description
Amethyst Ecos lets devices on the same local network discover each other,
form independent ecosystems and chat in a private Amethyst Table per
ecosystem. It needs no account, no cloud service and no internet
connection. Device identities are Ed25519 keys; the private seed is kept
in the desktop Secret Service keyring when available, or in an encrypted
per-user local store otherwise.

%prep
# Nothing to prepare: the release bundle is copied from bundle_dir.

%build
# Flutter builds the bundle before this spec runs.

%install
rm -rf %{buildroot}
mkdir -p %{buildroot}/opt/amethystecos
cp -a %{bundle_dir}/. %{buildroot}/opt/amethystecos/
install -d %{buildroot}/usr/bin
ln -s ../opt/amethystecos/amethystecos %{buildroot}/usr/bin/amethystecos
install -d %{buildroot}/usr/share/applications
install -m 0644 %{desktop_file} %{buildroot}/usr/share/applications/amethystecos.desktop
install -d %{buildroot}/usr/share/icons/hicolor/512x512/apps
install -m 0644 %{icon_file} %{buildroot}/usr/share/icons/hicolor/512x512/apps/amethystecos.png
install -d %{buildroot}/usr/lib/firewalld/services
install -m 0644 %{service_file} %{buildroot}/usr/lib/firewalld/services/amethystecos.xml

%files
/opt/amethystecos
/usr/bin/amethystecos
/usr/share/applications/amethystecos.desktop
/usr/share/icons/hicolor/512x512/apps/amethystecos.png
/usr/lib/firewalld/services/amethystecos.xml

%post
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || :
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q /usr/share/icons/hicolor || :
fi

%postun
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || :
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q /usr/share/icons/hicolor || :
fi

%changelog
* Fri Dec 18 2026 Amethyst Ecos <hello@amethystecos.local> - 1.0.0-1
- First release: identity, discovery, invitations, ecosystems, Amethyst Table.
