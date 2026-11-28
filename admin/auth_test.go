package main

import (
	"path/filepath"
	"testing"
)

func TestPasswordRoundTrip(t *testing.T) {
	st := &store{path: filepath.Join(t.TempDir(), "users.json")}
	if err := st.setPassword("burak", "kisa"); err == nil {
		t.Fatal("kısa şifre kabul edildi / short password accepted")
	}
	if err := st.setPassword("bad name!", "uzun-bir-sifre-123"); err == nil {
		t.Fatal("geçersiz ad kabul edildi / invalid name accepted")
	}
	if err := st.setPassword("burak", "uzun-bir-sifre-123"); err != nil {
		t.Fatal(err)
	}
	if !st.check("burak", "uzun-bir-sifre-123") {
		t.Fatal("doğru şifre reddedildi / correct password rejected")
	}
	if st.check("burak", "yanlis-sifre-12345") || st.check("yok", "uzun-bir-sifre-123") {
		t.Fatal("yanlış giriş kabul edildi / wrong login accepted")
	}
	// Dosyadan yeniden yükleme / reload from file
	st2 := &store{path: st.path}
	if err := st2.load(); err != nil || !st2.check("burak", "uzun-bir-sifre-123") {
		t.Fatal("yeniden yüklenen kayıt çalışmıyor / reloaded store fails", err)
	}
}

func TestZimName(t *testing.T) {
	for _, ok := range []string{"wikipedia_tr_all_maxi_2026-09.zim", "a.zim"} {
		if !zimName.MatchString(ok) {
			t.Errorf("reddedildi / rejected: %s", ok)
		}
	}
	for _, bad := range []string{"../x.zim", "a/b.zim", "x.zim.sha256", "x.txt", ".zim/../../etc"} {
		if zimName.MatchString(bad) {
			t.Errorf("kabul edildi / accepted: %s", bad)
		}
	}
}

func TestLimiter(t *testing.T) {
	l := &limiter{m: map[string]*attempts{}}
	for i := 0; i < 4; i++ {
		l.fail("1.2.3.4")
	}
	if l.blocked("1.2.3.4") != 0 {
		t.Fatal("4 hatada engellendi / blocked after 4 failures")
	}
	l.fail("1.2.3.4")
	if l.blocked("1.2.3.4") == 0 {
		t.Fatal("5 hatada engellenmedi / not blocked after 5 failures")
	}
	l.ok("1.2.3.4")
	if l.blocked("1.2.3.4") != 0 {
		t.Fatal("başarılı girişten sonra engel sürüyor / still blocked after success")
	}
}
