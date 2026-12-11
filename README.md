# Bilgi Arenası

Okullar için canlı, eş zamanlı bilgi yarışması. Arayüz GitHub Pages üzerinde, kimlik doğrulama ve veri Supabase üzerindedir.

## Yönetici kullanımı

1. Yönetici hesabıyla giriş yapın. Öğrenciler bölümünde öğrenci kullanıcı adı, sınıf ve şifresini girip hesap oluşturun. Türkçe harfler kullanılabilir; şifre en az 8 karakter olmalıdır.
2. Yarışma yönetimi > Yeni yarışma: başlık ve başlangıç tarih-saatini seçip kaydedin. Saat cihazınızın yerel saatidir.
3. Soru ekle: dört seçeneği, doğru yanıtı, soru süresini ve doğru cevabı gösterme süresini saniye olarak belirleyin. Sorular sıra numarasına göre açılır.
4. Yarışmanın görünürlüğünü açın. Öğrenciler önceden katılıp başlangıcı bekleyebilir; her soru sunucu saatine göre aynı anda açılır. Soru süresi dolunca doğru cevap gösterilir, sonraki soruya otomatik geçilir. Sonunda lider tablosu otomatik açılır.
5. Yarışma başladıktan sonra soruları veya saatleri değiştirmeyin; akış değişiklikten etkilenir. Soru başına bir yanıt alınır, en fazla 100 katılımcı lider tablosunda gösterilir.

`app.js` içindeki Supabase publishable anahtarı açık kullanım içindir. Gizli servis anahtarlarını asla depoya eklemeyin. `supabase/live-migration.sql` mevcut şemaya eklenen canlı yarışma altyapısını açıklar. Site adı ve karşılama metni Görünüm bölümünden değiştirilebilir.

Öğrenci kullanıcı adı, sınıfı ve puanı katılımcılara görünebilir. Okulun gizlilik ve veli izni kurallarını uygulayın. Öğrenci parolaları e-posta ile sıfırlanmaz; yönetici yeniler. Üretimde kullanmadan önce katılımcı sayınıza uygun yük ve tarayıcı/iframe testleri yapın.
