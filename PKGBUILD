# Maintainer: VillagerTom <villager-tom at proton dot me>

pkgname=bettbox-compatible-test-bin
_pkgname=Bettbox
# Upstream's "-test" tags are rolling and publish no release, so a build is
# identified by the CI run that produced it rather than by a tag alone.
#
#   pkgver  <upstream version> + "test" + <Actions run_number>
#   pkgrel  <Actions run_attempt>
#
# A different run means different upstream bytes, which is a pkgver change; a
# re-run of the same run keeps run_number but re-uploads the artifacts under new
# ids, which is what pkgrel tracks. vercmp orders both numerically, so 1.19.4
# < 1.19.5 and test99 < test100. Bump pkgrel further for packaging-only changes.
# Refresh all four values with update-source.sh.
pkgver=1.19.4test677
pkgrel=4
pkgdesc="Multi-platform Mihomo (Clash Meta) proxy client, rolling test channel from"
pkgdesc+=" GitHub Actions artifacts (GOAMD64=v1)"
arch=('x86_64')
url="https://github.com/appshubcc/Bettbox"
license=('GPL-3.0-or-later')
conflicts=(
    'bettbox'
    'bettbox-bin'
    'bettbox-pre'
    'bettbox-pre-bin'
    'bettbox-compatible'
    'bettbox-compatible-bin'
    'bettbox-compatible-pre'
    'bettbox-compatible-pre-bin'
)
provides=("${pkgname%-compatible-test-bin}=${pkgver}")
depends=(
    'gtk3'
    'libayatana-appindicator'
    'libayatana-indicator'
    'libkeybinder3'
)
optdepends=('polkit: for TUN authorization')
options=('!debug')

# Upstream's "-test" tags deliberately publish no GitHub release, so the build
# is pulled straight from the GitHub Actions run that pushed the tag. That
# endpoint rejects anonymous requests, hence the custom DLAGENT below, which
# adds the token read from ./.github-token (see gh-artifact-dl.sh, README.md).
# "https" comes first so it shadows makepkg.conf's plain-curl handler; the
# remaining entries are makepkg.conf's defaults, repeated because assigning
# DLAGENTS replaces the whole array.
DLAGENTS=(
    "https::${startdir}/gh-artifact-dl.sh -o %o"
    'file::/usr/bin/curl -qgC - -o %o %u'
    'ftp::/usr/bin/curl -qgfC - --ftp-pasv --retry 3 --retry-delay 3 -o %o %u'
    'http::/usr/bin/curl -qgb "" -fLC - --retry 3 --retry-delay 3 -o %o %u'
    'rsync::/usr/bin/rsync --no-motd -z %u %o'
    'scp::/usr/bin/scp -C %u %o'
)

source=("restart-bettbox.hook" "gh-artifact-dl.sh" "99-bettbox.rules" "bettbox.install")
# Artifact id of the Linux amd64 "compatible" .deb from that CI run. The id is
# immutable, so a given pkgver-pkgrel always resolves to the same bytes; refresh
# it with update-source.sh.
_artifact_id=11223121809
source_x86_64=(
    "${pkgname%-bin}-${pkgver}-${arch}.deb::https://api.github.com/repos/appshubcc/Bettbox/actions/artifacts/${_artifact_id}/zip"
)
sha256sums=('03d4aadb32c7a3876ac3dbafeb3d2ecd38b0fc87d19ff57d5dc46d452fd026a2'
            '68a86e0443e0cbb7c74756a57a5f9100b1a36582a39e93cd464dd276751f02b1'
            'f1a21fce8675e6bd03565f56d21954e9c13991426bdc38368cd1b85f6893a593'
            'c6a494309939447475c29c83020d0ad19b12bed0b3f5aaae3c7c8b5f32942d2b')
sha256sums_x86_64=('d97096517be646817e0acf542795f0728eabbc4441f354ef3422e9498bfc0224')
install=bettbox.install

prepare() {
    bsdtar -xf "${srcdir}/data."*
    # Upstream already ships Categories=Network; (line 8), so only the missing
    # StartupWMClass is inserted, right before StartupNotify=true (line 10).
    sed -i -e "
        s/Exec=${_pkgname}/Exec=${pkgname%-compatible-test-bin}/g
        s/Icon=${_pkgname}/Icon=${pkgname%-compatible-test-bin}/g
        10i\StartupWMClass=com.appshub.bettbox
    " "${srcdir}/usr/share/applications/${_pkgname}.desktop"
}

package() {
    install -Dm755 -d "${pkgdir}/usr/bin"
    ln -s "/usr/lib/${pkgname%-compatible-test-bin}/${_pkgname}" "${pkgdir}/usr/bin/${pkgname%-compatible-test-bin}"
    install -Dm755 -d "${pkgdir}/usr/lib/${pkgname%-compatible-test-bin}"
    cp -Pr --no-preserve=ownership "${srcdir}/usr/share/${_pkgname}/"* "${pkgdir}/usr/lib/${pkgname%-compatible-test-bin}/"
    install -Dm644 "${srcdir}/usr/share/applications/${_pkgname}.desktop" "${pkgdir}/usr/share/applications/${pkgname%-compatible-test-bin}.desktop"
    install -Dm644 "${srcdir}/usr/share/icons/hicolor/128x128/apps/${_pkgname}.png" "${pkgdir}/usr/share/icons/hicolor/128x128/apps/${pkgname%-compatible-test-bin}.png"
    install -Dm644 "${srcdir}/usr/share/icons/hicolor/256x256/apps/${_pkgname}.png" "${pkgdir}/usr/share/icons/hicolor/256x256/apps/${pkgname%-compatible-test-bin}.png"

    install -Dm644 -t "${pkgdir}/usr/share/libalpm/hooks/" "${srcdir}/restart-bettbox.hook"

    # Polkit rule for resolvectl command
    install -Dm644 "${srcdir}/99-bettbox.rules" \
        "${pkgdir}/usr/share/polkit-1/rules.d/99-bettbox.rules"
}
