package main

import "ymcensure/internal/launch"

// version — переменная, чтобы тестовую сборку можно было пометить другой версией через -ldflags -X
var version = "v2.3.8"

func main() {
	launch.Run(launch.Options{Version: version, NoUpdates: true})
}
