storage "file" {
  path = "/vault/data"
}

listener "tcp" {
  address     = "0.0.0.0:8200"
  tls_disable = 1 # internal-only network (net_vault); TLS terminates at the Cloudflare Tunnel for public access
}

api_addr = "http://0.0.0.0:8200"
ui       = true
