<p align="center"><img src="docs/icon.png" width="128" alt=""></p>

<h1 align="center">Kare</h1>

<p align="center">Mac için ekran görüntüsü aracı. Bıraktığın anda panoda.</p>

<p align="center"><a href="README.md">English</a></p>

![Seçimin üzerine çizim](docs/draw.png)

| Kısayol | |
|---|---|
| ⇧⌘4 | Alan seç ve kopyala |
| ⇧⌘3 | Bütün ekranı kopyala |
| ⇧⌘2 | Seç, üzerine çiz, kopyala |
| ⇧⌘1 | Geçmiş |
| ⇧⌘6 | Ekrandan yazı seç |

## Yakala ve çiz

Sürükleyerek alan seç, tıklayarak pencereyi al, ↩ ile bütün ekranı kopyala. Seçerken ekran donar, açık menüler de görüntüye girer. Ok, kutu, daire, kalem, fosforlu, yazı, numara ve gizleme birer tuş uzağında; tuşunu görmek için düğmenin üstünde bekle.

## Ekrandan yazı seç

![Donmuş ekranda yazı seçme](docs/text.png)

Ekran kararır, yazılar aydınlık kalır. Yazının üstünden sürüklersen metin gibi, boşluktan sürüklersen alan olarak seçer. Tablolar sütunlarıyla gelir. Okuma Apple Vision ile bu Mac'te yapılır; arada bir harf şaşabilir.

## Geçmiş

![Birden çok öğe seçili geçmiş](docs/history.png)

Yakaladığın ve kopyaladığın her şey saklanır; görüntülerin içindeki yazı da aranır. Tıkla kopyala, istediğin uygulamaya sürükle ya da ⌘ ile birkaçını seçip birlikte bırak. İlk sürüklemeden sonra panel sen kapatana kadar açık kalır.

Görüntüler `~/Pictures/Kare` içinde sıradan PNG dosyalarıdır. Sabitlemediklerin 90 gün sonra kaldırılır; süreyi değiştirebilirsin.

## Kısayolların

![Klavye üzerinde kısayol düzenleme](docs/shortcuts.png)

Hepsi Ayarlar'dan değişir. macOS'un kullandığı bir kısayolu seçersen Kare açıkken onu devralır, kapanınca geri verir; sistem ayarlarına yazmaz. Bunun için belgelenmemiş sistem işlevleri kullanır, ileride bir macOS sürümü bunu bozabilir.

## Gizlilik

Görüntüler, yazılar ve geçmiş bu Mac'te kalır. Kare yalnız GitHub'a, günde bir kez yeni sürüm var mı diye bağlanır; Ayarlar'dan kapatabilirsin. Parola yöneticilerinin gizli işaretlediği kopyalar kaydedilmez; pano geçmişini menüden duraklatabilirsin.

## Kurulum

macOS 14 ve üzeri, Apple silicon ya da Intel:

```sh
curl -fsSL https://raw.githubusercontent.com/alpermercan/kare/main/install.sh | bash
```

İlk açılışta macOS Ekran Kaydı izni ister. Yeni sürüm çıkınca menü çubuğundaki menüden kurabilirsin.

Uygulama imzalı ama henüz Apple onayından (notarization) geçmedi. Yukarıdaki komut imzayı kendisi doğrular. Zip dosyasını tarayıcıyla indirirsen macOS ilk açılışı engeller; Sistem Ayarları > Gizlilik ve Güvenlik bölümünden izin vermen gerekir.

## Geliştirme

Xcode yeterli, başka bağımlılık yok.

```sh
git clone https://github.com/alpermercan/kare.git
cd kare
./build.sh --install
```

Apple Development sertifikan yoksa geçici imza kullanılır ve macOS her derlemeden sonra izni yeniden sorar.

```sh
swift build
APP_TEST_HOME=/tmp/app-test .build/debug/App --selftest
```

Sınama gerçek ekranı görünmeden bu klasöre yakalar ve ayrı bir pano kullanır. Terminal'in Ekran Kaydı izni olmalı.

Uygulamanın adı `app.env` içinde durur. Değiştirip `./build.sh --install` çalıştırınca izinler, ayarlar ve geçmiş korunur. `./release.sh "notlar"` `app.env` içindeki sürümü yayımlar. Çatallayıp yayımlarsan oradaki `REPOSITORY` ve `TEAM_ID` değerlerini, `install.sh` başındakileri, `Resources/Info.plist` ve `AppInfo.swift` içindeki kimliği de değiştir.

Esin kaynakları: Lightshot, [Tendedero](https://github.com/alejandrobujan/tendedero) ve [ClipBoardLine](https://github.com/orkunisitmak/clipboardline).

[MIT](LICENSE) © Alper Mercan
