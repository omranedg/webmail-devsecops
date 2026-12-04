# Durcissement des fichiers Docker Compose de la plateforme (job iac de devsecops.yml) :
#   conftest test deploy/compose.*.yml --policy security/policy/compose --namespace compose
#
# Chaque service respecte ces règles, sauf exception structurelle justifiée ci-dessous (relue en revue
# de code comme le reste). Messages "[CMP-xxx] service : explication", repris par
# scripts/ci/security_report.py dans la catégorie iac : deny → high (bloquant en PR), warn → low.
package compose

import rego.v1

services := object.get(input, "services", {})

# Exceptions structurelles : service → règles levées, avec la raison
exceptions := {
	# Collecte des logs : Alloy lit l'API Docker. ":ro" ne protège pas l'API (le socket reste
	# utilisable en écriture) : accès équivalent à root sur l'hôte, accepté pour ce collecteur.
	"alloy": {"CMP-004"},
	# Métriques des conteneurs : cAdvisor lit les cgroups, /dev/kmsg et le disque de Docker.
	"cadvisor": {"CMP-003", "CMP-006"},
	# Métriques de l'hôte : espace de PID et système de fichiers de l'hôte, en lecture seule.
	"node-exporter": {"CMP-005", "CMP-006"},
	# Postfix : postdrop est setgid, incompatible avec no-new-privileges.
	"mailserver": {"CMP-007"},
	# Initialisation des volumes (chown) en root, sans réseau, 16 Mo, arrêtée aussitôt.
	"volumes-init": {"CMP-008"},
	# Sonde de sécurité en exécution : lit les appels système (eBPF : SYS_ADMIN, SYS_RESOURCE,
	# SYS_PTRACE), /proc et /etc de l'hôte, et l'API Docker pour nommer les conteneurs. Sans réseau.
	"falco": {"CMP-003", "CMP-004", "CMP-006"},
}

excepted(name, rule) if rule in object.get(exceptions, name, set())

volume_source(v) := split(v, ":")[0] if is_string(v)

volume_source(v) := object.get(v, "source", "") if is_object(v)

sensitive_host_path(p) if p == "/"

sensitive_host_path(p) if trim_right(p, "/") in {"/etc", "/proc", "/sys", "/dev", "/boot", "/root", "/run", "/var/run", "/var/lib/docker"}

# CMP-001 : image épinglée par digest (les services construits par le projet en sont dispensés)
deny contains msg if {
	some name, svc in services
	not svc.build
	image := object.get(svc, "image", "")
	not contains(image, "@sha256:")
	not excepted(name, "CMP-001")
	msg := sprintf("[CMP-001] %s : image non épinglée par digest (%s)", [name, image])
}

# CMP-002 : port publié uniquement sur 127.0.0.1 (accès depuis Windows par tunnel SSH)
loopback(port) if {
	is_string(port)
	startswith(port, "127.0.0.1:")
}

loopback(port) if {
	is_object(port)
	port.host_ip == "127.0.0.1"
}

deny contains msg if {
	some name, svc in services
	some port in object.get(svc, "ports", [])
	not loopback(port)
	not excepted(name, "CMP-002")
	msg := sprintf("[CMP-002] %s : port publié sur toutes les interfaces (%v), le lier à 127.0.0.1", [name, port])
}

# CMP-003 : ni conteneur privilégié, ni périphérique de l'hôte, ni capacité dangereuse
deny contains msg if {
	some name, svc in services
	svc.privileged == true
	not excepted(name, "CMP-003")
	msg := sprintf("[CMP-003] %s : conteneur privilégié", [name])
}

deny contains msg if {
	some name, svc in services
	count(object.get(svc, "devices", [])) > 0
	not excepted(name, "CMP-003")
	msg := sprintf("[CMP-003] %s : périphérique de l'hôte exposé (%v)", [name, svc.devices])
}

deny contains msg if {
	some name, svc in services
	some cap in object.get(svc, "cap_add", [])
	upper(cap) in {"ALL", "SYS_ADMIN", "SYS_PTRACE", "SYS_MODULE", "NET_ADMIN", "DAC_READ_SEARCH", "SYS_RAWIO"}
	not excepted(name, "CMP-003")
	msg := sprintf("[CMP-003] %s : capacité dangereuse ajoutée (%s)", [name, cap])
}

# CMP-004 : pas de socket Docker (":ro" n'empêche pas d'utiliser l'API)
deny contains msg if {
	some name, svc in services
	some v in object.get(svc, "volumes", [])
	contains(volume_source(v), "docker.sock")
	not excepted(name, "CMP-004")
	msg := sprintf("[CMP-004] %s : socket Docker monté (accès root à l'hôte, même en :ro)", [name])
}

# CMP-005 : pas d'espace de noms de l'hôte
deny contains msg if {
	some name, svc in services
	some key in ["pid", "ipc", "network_mode", "uts", "userns_mode"]
	object.get(svc, key, "") == "host"
	not excepted(name, "CMP-005")
	msg := sprintf("[CMP-005] %s : espace de noms de l'hôte partagé (%s: host)", [name, key])
}

# CMP-006 : pas de répertoire sensible de l'hôte monté
deny contains msg if {
	some name, svc in services
	some v in object.get(svc, "volumes", [])
	sensitive_host_path(volume_source(v))
	not excepted(name, "CMP-006")
	msg := sprintf("[CMP-006] %s : répertoire sensible de l'hôte monté (%s)", [name, volume_source(v)])
}

# CMP-007 : no-new-privileges (bloque l'élévation par setuid/setgid)
no_new_privileges(svc) if {
	some opt in object.get(svc, "security_opt", [])
	opt in {"no-new-privileges:true", "no-new-privileges=true", "no-new-privileges"}
}

deny contains msg if {
	some name, svc in services
	not no_new_privileges(svc)
	not excepted(name, "CMP-007")
	msg := sprintf("[CMP-007] %s : no-new-privileges absent (security_opt)", [name])
}

# CMP-008 : exécution explicite en root (signalée, non bloquante)
root_user(u) if u in {"0", "root"}

root_user(u) if startswith(u, "0:")

root_user(u) if startswith(u, "root:")

warn contains msg if {
	some name, svc in services
	root_user(sprintf("%v", [object.get(svc, "user", "")]))
	not excepted(name, "CMP-008")
	msg := sprintf("[CMP-008] %s : exécuté explicitement en root (user: %v)", [name, svc.user])
}

# CMP-009 : limite mémoire (un service emballé ne doit pas affamer la VM)
deny contains msg if {
	some name, svc in services
	not svc.mem_limit
	not svc.deploy.resources.limits.memory
	not excepted(name, "CMP-009")
	msg := sprintf("[CMP-009] %s : pas de limite mémoire (mem_limit)", [name])
}
