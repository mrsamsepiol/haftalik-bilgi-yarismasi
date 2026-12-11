# Bilgi Arenası

Okullar için mobil uyumlu haftalık bilgi yarışması. Statik arayüz GitHub Pages, kullanıcı kimlik doğrulama ve veriler Supabase üzerindedir. Yönetici panelinden yarışma, soru, öğrenci, site adı ve sonuç görünürlüğü yönetilir.

## Kullanım

1. Siteye giriş yapın. İlk kurulum için size özel tek kullanımlık kurulum kodu ve güçlü şifre gereklidir.
2. Öğrenciler bölümünden hesapları oluşturun; kullanıcı adı ve şifrelerini güvenli şekilde iletin.
3. Yarışma yönetiminde yarışmayı, tarihleri ve soruları ekleyin; görünürlüğü açın.
4. Sonuçları göstermek için hem yarışmanın sonuç seçeneğini hem de Görünüm bölümündeki genel skor iznini açın. Sonuçlar yarışma bitince görünür.

Başlangıç ve bitiş cihazın yerel saat diliminde girilir. Puanlama ve zaman kontrolü sunucu tarafındadır. Sayfalar GitHub Pages'te yayımlandıktan sonra K12 sayfası izin veriyorsa iframe ile eklenebilir. Kullanıcıların tarayıcılarında gömülü sayfanın yerel depolamayı kullanmasına izin verilmesi gerekebilir.

## Kod

- `index.html`, `style.css`, `app.js`: arayüz. `app.js` içindeki Supabase publishable anahtarı herkese açık kullanım içindir; gizli servis anahtarını asla depoya eklemeyin.
- `supabase/schema.sql`: veri yapısının temel şeması; yeniden kurulumda SETUP_HASH için tek kullanımlık kurulum kodunun SHA-256 özetini güvenli şekilde girin. Mevcut kurulumda çalıştırmayın.
- `supabase/manage-users.ts`: hesap yönetimi Edge Function kaynak kodu. Servis anahtarı sadece sunucu ortamından okunur.

İsimler ve skorlar öğrencilere görünür hale getirilebilir; yayınlamadan önce okulun gizlilik ve veli onayı kurallarını değerlendirin. Gerçek e-posta kullanılmadığından öğrenci şifresini yönetici sıfırlar.
