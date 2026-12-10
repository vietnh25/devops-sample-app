# devops-sample-app

Repo mẫu để luyện quy trình DevOps: app Spring Boot nhỏ, CI bằng GitHub Actions,
nhánh `main` được bảo vệ và mọi thay đổi đi qua Pull Request.

## Chạy local
```bash
mvn verify            # build + test
java -jar target/app.jar
curl localhost:8080/api/hello
curl localhost:8080/actuator/health
```

## Quy trình làm việc (GitHub Flow)
1. Tạo nhánh từ `main`: `git switch -c feat/ten-tinh-nang`
2. Commit theo Conventional Commits (`feat:`, `fix:`, `chore:` ...)
3. Push và mở PR vào `main`, điền PR template
4. CI (`build-and-test`, `lint-deploy-configs`) phải xanh
5. Giải quyết hết comment review, rồi **Squash and merge**
6. Nhánh tự xoá sau khi merge

## Luật bảo vệ nhánh `main` (ruleset)
| Luật | Giá trị |
|---|---|
| Bắt buộc Pull Request | Có |
| Số approval tối thiểu | 0 (repo cá nhân không tự approve được PR của mình; tăng lên 1 khi có thêm người) |
| Comment review phải được resolve | Có |
| Status check bắt buộc | `build-and-test`, `lint-deploy-configs` (nhánh phải cập nhật với `main`) |
| Lịch sử tuyến tính | Có (chỉ squash/rebase) |
| Cấm force push / xoá nhánh | Có |

## Cấu trúc
```
src/            app Spring Boot (Java 21)
deploy/         systemd, Nginx, logrotate, script vận hành
.github/        CI, CODEOWNERS, PR template, Dependabot
```

### Áp dụng ruleset
File [`.github/rulesets/protect-main.json`](.github/rulesets/protect-main.json) chứa đúng các luật trên.
Vào **Settings → Rules → Rulesets → New ruleset → Import a ruleset**, chọn file này rồi **Create**.
Hoặc dùng CLI: `gh api -X POST repos/<owner>/devops-sample-app/rulesets --input .github/rulesets/protect-main.json`

Thiết lập merge khuyến nghị (**Settings → General → Pull Requests**): chỉ bật *Allow squash merging*
và *Allow rebase merging*, bật *Automatically delete head branches*.
