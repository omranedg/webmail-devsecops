# Tests de la politique Compose : conftest verify --policy security/policy/compose
package compose

import rego.v1

hardened := {
	"image": "nginx:1.29@sha256:0000000000000000000000000000000000000000000000000000000000000000",
	"ports": ["127.0.0.1:8080:8080"],
	"security_opt": ["no-new-privileges:true"],
	"mem_limit": "64m",
}

svc(extra) := object.union(hardened, extra)

test_hardened_service_passes if {
	count(deny) == 0 with input as {"services": {"web": hardened}}
	count(warn) == 0 with input as {"services": {"web": hardened}}
}

test_built_service_needs_no_digest if {
	count(deny) == 0 with input as {"services": {"app": svc({"image": "webmail/roundcube:local", "build": {"context": "../app"}})}}
}

test_tag_only_image_is_denied if {
	count(deny) == 1 with input as {"services": {"web": svc({"image": "nginx:1.29"})}}
}

test_port_on_all_interfaces_is_denied if {
	count(deny) == 1 with input as {"services": {"web": svc({"ports": ["8080:8080"]})}}
}

test_long_syntax_loopback_port_passes if {
	count(deny) == 0 with input as {"services": {"web": svc({"ports": [{"target": 8080, "published": 8080, "host_ip": "127.0.0.1"}]})}}
}

test_privileged_is_denied if {
	count(deny) == 1 with input as {"services": {"web": svc({"privileged": true})}}
}

test_docker_socket_is_denied_even_read_only if {
	count(deny) == 1 with input as {"services": {"web": svc({"volumes": ["/var/run/docker.sock:/var/run/docker.sock:ro"]})}}
}

test_host_pid_and_root_fs_are_denied if {
	count(deny) == 2 with input as {"services": {"web": svc({"pid": "host", "volumes": ["/:/host:ro"]})}}
}

test_missing_no_new_privileges_is_denied if {
	count(deny) == 1 with input as {"services": {"web": svc({"security_opt": []})}}
}

test_missing_memory_limit_is_denied if {
	count(deny) == 1 with input as {"services": {"web": object.remove(hardened, ["mem_limit"])}}
}

test_root_user_only_warns if {
	inp := {"services": {"web": svc({"user": "0:0"})}}
	count(deny) == 0 with input as inp
	count(warn) == 1 with input as inp
}

test_documented_exception_is_honoured if {
	count(deny) == 0 with input as {"services": {"cadvisor": svc({"privileged": true, "volumes": ["/sys:/sys:ro"]})}}
}
