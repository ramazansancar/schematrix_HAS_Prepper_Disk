// has-admin: HAS_PrepperDisk yönetim paneli (Pi ve Docker için ortak).
// has-admin: HAS_PrepperDisk admin panel (shared by the Pi and Docker installs).
//
// Panel kendi başına iş yapmaz; repodaki betikleri çağırır (download-content.sh, verify-content.sh).
// The panel does no work by itself; it runs the scripts in the repo (download-content.sh, verify-content.sh).
//
// Kullanım / usage:
//
//	has-admin                        sunucuyu başlat / start the server
//	has-admin reset-password <ad> [--stdin]  şifreyi sıfırla: rastgele ya da girdiden / reset: random or from stdin
//	has-admin setup-code             ilk kurulum kodunu göster / show the first-run setup code
//
// Ayarlar ortam değişkenleriyle / settings via environment variables:
//
//	HAS_ADMIN_ADDR    127.0.0.1:8090   yalnız nginx arkasından / only behind nginx
//	HAS_ADMIN_PREFIX  /admin           adres öneki / URL prefix
//	HAS_ADMIN_DATA    /library/has-admin  kullanıcılar, kurulum kodu, son iş kaydı / users, setup code, last job log
//	HAS_REPO          /opt/has         scripts/ ve config/ klasörlerinin olduğu yer / where scripts/ and config/ live
//	HAS_LIBRARY       /library
package main

import (
	"bufio"
	"fmt"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
)

type config struct {
	addr, prefix, data, repo, library string
}

func env(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}

func loadConfig() config {
	return config{
		addr:    env("HAS_ADMIN_ADDR", "127.0.0.1:8090"),
		prefix:  env("HAS_ADMIN_PREFIX", "/admin"),
		data:    env("HAS_ADMIN_DATA", "/library/has-admin"),
		repo:    env("HAS_REPO", "/opt/has"),
		library: env("HAS_LIBRARY", "/library"),
	}
}

func (c config) zimDir() string { return filepath.Join(c.library, "zims", "content") }

func main() {
	log.SetFlags(0)
	cfg := loadConfig()
	if err := os.MkdirAll(cfg.data, 0o700); err != nil {
		log.Fatalf("HATA / ERROR: %s oluşturulamadı / could not be created: %v", cfg.data, err)
	}
	st := &store{path: filepath.Join(cfg.data, "users.json")}
	if err := st.load(); err != nil {
		log.Fatalf("HATA / ERROR: %v", err)
	}

	args := os.Args[1:]
	if len(args) > 0 {
		switch args[0] {
		case "reset-password":
			// --stdin: yeni şifre standart girdiden okunur (ekrana yazılmaz); yoksa rastgele üretilir.
			// --stdin: the new password is read from standard input (not printed); otherwise a random one is made.
			if len(args) < 2 || len(args) > 3 || (len(args) == 3 && args[2] != "--stdin") {
				log.Fatal("kullanım / usage: has-admin reset-password <kullanıcı / user> [--stdin]")
			}
			pw, show := randomPassword(), true
			if len(args) == 3 {
				line, _ := bufio.NewReader(os.Stdin).ReadString('\n')
				pw, show = strings.TrimRight(line, "\r\n"), false
			}
			if err := st.setPassword(args[1], pw); err != nil {
				log.Fatalf("HATA / ERROR: %v", err)
			}
			if show {
				fmt.Printf("Yeni şifre / new password (%s): %s\n", args[1], pw)
			} else {
				fmt.Printf("Şifre değişti / password changed (%s)\n", args[1])
			}
			fmt.Println("Bu kullanıcının açık oturumları kapandı / this user's open sessions were closed")
			return
		case "setup-code":
			if st.hasUsers() {
				fmt.Println("Kullanıcı zaten var; kurulum kodu gerekmiyor / a user already exists; no setup code needed")
				return
			}
			code, err := setupCode(cfg.data)
			if err != nil {
				log.Fatalf("HATA / ERROR: %v", err)
			}
			fmt.Println(code)
			return
		default:
			log.Fatalf("bilinmeyen komut / unknown command: %s", args[0])
		}
	}

	if !st.hasUsers() {
		code, err := setupCode(cfg.data)
		if err != nil {
			log.Fatalf("HATA / ERROR: %v", err)
		}
		log.Printf("İlk kurulum: %s/ adresinde kullanıcı oluşturun. Kurulum kodu / first-run setup code: %s", cfg.prefix, code)
	}

	app := newApp(cfg, st)
	srv := &http.Server{
		Addr:              cfg.addr,
		Handler:           app.routes(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      60 * time.Second,
		MaxHeaderBytes:    16 << 10,
	}
	log.Printf("has-admin %s üzerinde / listening on %s (önek / prefix %s)", cfg.addr, cfg.addr, cfg.prefix)
	log.Fatal(srv.ListenAndServe())
}
