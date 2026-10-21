extends Node
## A tiny local HTTP server for tests: answers every request with `status` and
## `lines`, sent as separate chunks (chunked transfer encoding), so streaming
## code sees the body arrive in pieces. Records each request it gets.

var port := 0
var status := 200
## Body lines, each sent as its own chunk followed by "\n".
var lines: Array[String] = []
## Every request received: {method_line, body}.
var requests: Array[Dictionary] = []

var _server := TCPServer.new()
var _clients: Array[Dictionary] = []


## Starts listening on a free local port.
func _ready() -> void:
	_server.listen(0, "127.0.0.1")
	port = _server.get_local_port()


## The address to point a provider at.
func address() -> String:
	return "http://127.0.0.1:%d" % port


## Accepts connections and answers each complete request.
func _process(_delta: float) -> void:
	while _server.is_connection_available():
		_clients.append({"peer": _server.take_connection(), "data": ""})
	for client in _clients.duplicate():
		var peer: StreamPeerTCP = client.peer
		peer.poll()
		var available := peer.get_available_bytes()
		if available > 0:
			client.data += peer.get_utf8_string(available)
		var head_end: int = client.data.find("\r\n\r\n")
		if head_end == -1:
			continue
		var head: String = client.data.left(head_end)
		var length := 0
		for header in head.split("\r\n"):
			if header.to_lower().begins_with("content-length:"):
				length = header.get_slice(":", 1).strip_edges().to_int()
		var body: String = client.data.substr(head_end + 4)
		if body.to_utf8_buffer().size() < length:
			continue
		requests.append({"method_line": head.get_slice("\r\n", 0), "body": body})
		_respond(peer)
		_clients.erase(client)


## Sends the canned response and closes the connection.
func _respond(peer: StreamPeerTCP) -> void:
	var reason := "OK" if status == 200 else "Error"
	var out := "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n" % [status, reason]
	for line in lines:
		var chunk := (line + "\n").to_utf8_buffer()
		out += "%x\r\n" % chunk.size() + line + "\n\r\n"
	out += "0\r\n\r\n"
	peer.put_data(out.to_utf8_buffer())
	peer.disconnect_from_host()


## Stops listening.
func _exit_tree() -> void:
	_server.stop()
