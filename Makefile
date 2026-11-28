BINARY = YMcensure.exe
GO = go

.PHONY: build run clean tidy icon

# Только Windows: окно на WebView2, патч рассчитан на Windows-версию клиента.
# -H=windowsgui убирает консольное окно при запуске.
build:
	GOOS=windows GOARCH=amd64 $(GO) build -ldflags "-H=windowsgui -s -w $(LDEXTRA)" -o $(BINARY) ./cmd/YMcensure

# Значок exe: go build сам подхватывает .syso из папки пакета.
# Пересобирать только при смене assets/icon_black.ico (нужен windres из MinGW).
icon:
	cd cmd/YMcensure && windres -O coff -F pe-x86-64 -i YMcensure.rc -o rsrc_windows_amd64.syso

run:
	$(GO) run ./cmd/YMcensure

tidy:
	$(GO) mod tidy

clean:
	rm -f $(BINARY)
