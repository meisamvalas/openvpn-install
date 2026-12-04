#!/bin/bash
#
# OpenVPN Personal Manager
# Repository: https://github.com/meisamvalas/openvpn-install
#
# Personal maintenance and extensions by Valas.
# Based on prior open-source work by hwdsl2, Nyr, and contributors.
#
# Original copyright notices:
# Copyright (c) 2022-2026 Lin Song <linsongui@gmail.com>
# Copyright (c) 2013-2023 Nyr
#
# Released under the MIT License. See LICENSE.txt for details.

exiterr()  { echo "Error: $1" >&2; exit 1; }
exiterr2() { exiterr "'apt-get install' failed."; }
exiterr3() { exiterr "'yum install' failed."; }
exiterr4() { exiterr "'zypper install' failed."; }
exiterr5() { exiterr "'dnf install' failed."; }

check_ip() {
	IP_REGEX='^(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])$'
	printf '%s' "$1" | tr -d '\n' | grep -Eq "$IP_REGEX"
}

check_pvt_ip() {
	# Include RFC 6598 shared address space, which is commonly used behind carrier-grade NAT.
	IPP_REGEX='^(10|127|172\.(1[6-9]|2[0-9]|3[0-1])|192\.168|169\.254|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7]))\.'
	printf '%s' "$1" | tr -d '\n' | grep -Eq "$IPP_REGEX"
}

check_dns_name() {
	FQDN_REGEX='^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$'
	printf '%s' "$1" | tr -d '\n' | grep -Eq "$FQDN_REGEX"
}

check_root() {
	if [ "$(id -u)" != 0 ]; then
		exiterr "This installer must be run as root. Try 'sudo bash $0'"
	fi
}

check_shell() {
	# Detect Debian users running the script with "sh" instead of bash
	if readlink /proc/$$/exe | grep -q "dash"; then
		exiterr 'This installer needs to be run with "bash", not "sh".'
	fi
}

check_kernel() {
	# Detect OpenVZ 6
	if [[ $(uname -r | cut -d "." -f 1) -eq 2 ]]; then
		exiterr "The system is running an old kernel, which is incompatible with this installer."
	fi
}

check_os() {
	if grep -qs "ubuntu" /etc/os-release; then
		os="ubuntu"
		os_version=$(grep 'VERSION_ID' /etc/os-release | cut -d '"' -f 2 | tr -d '.')
		if [[ -z "$os_version" || ! "$os_version" =~ ^[0-9]+$ || "$os_version" -lt 2004 ]]; then
			ubuntu_codename=$(grep 'UBUNTU_CODENAME' /etc/os-release | cut -d '=' -f 2 | tr -d '"')
			case "$ubuntu_codename" in
				focal)    os_version=2004 ;;
				jammy)    os_version=2204 ;;
				noble)    os_version=2404 ;;
				resolute) os_version=2604 ;;
			esac
		fi
		group_name="nogroup"
	elif [[ -e /etc/debian_version ]]; then
		os="debian"
		os_version=$(grep -oE '[0-9]+' /etc/debian_version | head -1)
		if [[ -z "$os_version" ]]; then
			debian_codename=$(grep '^DEBIAN_CODENAME' /etc/os-release 2>/dev/null | cut -d '=' -f 2)
			case "$debian_codename" in
				buster)   os_version=10 ;;
				bullseye) os_version=11 ;;
				bookworm) os_version=12 ;;
				trixie)   os_version=13 ;;
			esac
		fi
		group_name="nogroup"
	elif grep -qs "Alibaba Cloud Linux" /etc/system-release 2>/dev/null; then
		os="centos"
		al_ver=$(grep -oE '[0-9]+' /etc/system-release | head -1)
		if [[ "$al_ver" -ge 3 ]]; then
			os_version=9
		else
			os_version=7
		fi
		group_name="nobody"
	elif [[ -e /etc/almalinux-release || -e /etc/rocky-release || -e /etc/centos-release ]]; then
		os="centos"
		os_version=$(grep -shoE '[0-9]+' /etc/almalinux-release /etc/rocky-release /etc/centos-release | head -1)
		group_name="nobody"
	elif grep -qs "Amazon Linux release 2 " /etc/system-release; then
		os="centos"
		os_version="7"
		group_name="nobody"
	elif grep -qs "Amazon Linux release 2023" /etc/system-release; then
		os="amzn"
		os_version="2023"
		group_name="nobody"
	elif [[ -e /etc/fedora-release ]]; then
		os="fedora"
		os_version=$(grep -oE '[0-9]+' /etc/fedora-release | head -1)
		group_name="nobody"
	elif [[ -e /etc/redhat-release ]]; then
		os="rhel"
		os_version=$(grep -oE '[0-9]+' /etc/redhat-release | head -1)
		group_name="nobody"
	elif [[ -e /etc/SUSE-brand && "$(head -1 /etc/SUSE-brand)" == "openSUSE" ]] \
		|| grep -qs '^ID=.*opensuse' /etc/os-release; then
		os="openSUSE"
		if [[ -e /etc/SUSE-brand ]]; then
			os_version=$(tail -1 /etc/SUSE-brand | grep -oE '[0-9\\.]+')
		else
			os_version=$(grep 'VERSION_ID' /etc/os-release | cut -d '"' -f 2)
		fi
		group_name="nogroup"
	else
		exiterr "This installer seems to be running on an unsupported distribution.
Supported distros are Ubuntu, Debian, AlmaLinux, Rocky Linux, CentOS, RHEL, Fedora, openSUSE and Amazon Linux 2023."
	fi
}

check_os_ver() {
	if [[ "$os" == "ubuntu" && "$os_version" -lt 2004 ]]; then
		exiterr "Ubuntu 20.04 or higher is required to use this installer.
This version of Ubuntu is too old and unsupported."
	fi
	if [[ "$os" == "debian" && "$os_version" -lt 12 ]]; then
		exiterr "Debian 12 or higher is required to use this installer.
This version of Debian is too old and unsupported."
	fi
	if [[ "$os" == "centos" && "$os_version" -lt 8 ]]; then
		if ! grep -qs "Amazon Linux release 2 " /etc/system-release; then
			exiterr "CentOS 8 or higher is required to use this installer.
This version of CentOS is too old and unsupported."
		fi
	fi
	if [[ "$os" == "rhel" && "$os_version" -lt 8 ]]; then
		exiterr "RHEL 8 or higher is required to use this installer.
This version of RHEL is too old and unsupported."
	fi
}

check_tun() {
	if [[ ! -e /dev/net/tun ]] || ! ( exec 7<>/dev/net/tun ) 2>/dev/null; then
		exiterr "The system does not have the TUN device available.
TUN needs to be enabled before running this installer."
	fi
}

set_client_name() {
	# Allow a limited set of characters to avoid conflicts
	client=$(sed 's/[^0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_-]/_/g' <<< "$unsanitized_client")
}

parse_args() {
	while [ "$#" -gt 0 ]; do
		case "$1" in
			--addclient|--exportclient|--revokeclient)
				if [ "$#" -lt 2 ] || [ -z "$2" ] || [[ "$2" == -* ]]; then show_usage "Option '$1' requires a client name."; fi
				case "$1" in --addclient) add_client=1 ;; --exportclient) export_client=1 ;; --revokeclient) revoke_client=1 ;; esac
				unsanitized_client="$2"; shift 2 ;;
			--listclients) list_clients=1; shift ;;
			--changeport)
				if [ "$#" -lt 2 ] || [ -z "$2" ] || [[ "$2" == -* ]]; then show_usage "Option '--changeport' requires a port."; fi
				change_port_action=1; requested_port="$2"; shift 2 ;;
			--uninstall) remove_ovpn=1; shift ;;
			--yes) assume_yes=1; shift ;;
			-h|--help) show_usage ;;
			*) show_usage "Unknown parameter: $1" ;;
		esac
	done
}

check_args() {
	if [ "$((add_client + export_client + list_clients + revoke_client))" -gt 1 ]; then show_usage "Specify only one client-management action."; fi
	if [ "$remove_ovpn" = 1 ] && [ "$((add_client + export_client + list_clients + revoke_client + change_port_action))" -gt 0 ]; then show_usage "'--uninstall' cannot be combined with another action."; fi
	if [ "$change_port_action" = 1 ] && [ "$((add_client + export_client + list_clients + revoke_client))" -gt 0 ]; then show_usage "'--changeport' cannot be combined with another action."; fi
	if [ "$change_port_action" = 1 ] && [[ ! "$requested_port" =~ ^[0-9]+$ || "$requested_port" -lt 1 || "$requested_port" -gt 65535 ]]; then show_usage "'--changeport' requires a port from 1 to 65535."; fi
	if [ "$assume_yes" = 1 ] && [ "$remove_ovpn" = 0 ] && [ "$revoke_client" = 0 ]; then show_usage "'--yes' can only be used with '--revokeclient' or '--uninstall'."; fi
	if [ ! -e "$OVPN_CONF" ]; then
		[ "$add_client" = 0 ] || exiterr "Set up OpenVPN before adding a client."
		[ "$export_client" = 0 ] || exiterr "Set up OpenVPN before exporting a client."
		[ "$list_clients" = 0 ] || exiterr "Set up OpenVPN before listing clients."
		[ "$revoke_client" = 0 ] || exiterr "Set up OpenVPN before revoking a client."
		[ "$remove_ovpn" = 0 ] || exiterr "OpenVPN is not installed on this server."
		[ "$change_port_action" = 0 ] || exiterr "Set up OpenVPN before changing its port."
	fi
	if [ "$add_client" = 1 ]; then
		set_client_name
		[ -n "$client" ] || exiterr "Invalid client name."
		[ ! -e "/etc/openvpn/server/easy-rsa/pki/issued/$client.crt" ] || exiterr "$client already exists."
	fi
	if [ "$export_client" = 1 ] || [ "$revoke_client" = 1 ]; then
		set_client_name
		[ -n "$client" ] && [ -e "/etc/openvpn/server/easy-rsa/pki/issued/$client.crt" ] || exiterr "Invalid client name, or client does not exist."
		grep -q "^V.*CN=$client$" /etc/openvpn/server/easy-rsa/pki/index.txt || exiterr "Client does not have a currently valid certificate."
	fi
}

check_nftables() {
	if [ "$os" = "centos" ] || [ "$os" = "rhel" ] || [ "$os" = "amzn" ]; then
		if grep -qs "hwdsl2 VPN script" /etc/sysconfig/nftables.conf \
			|| systemctl is-active --quiet nftables 2>/dev/null; then
			exiterr "This system has nftables enabled, which is not supported by this installer."
		fi
	fi
}

install_wget() {
	if hash wget 2>/dev/null || hash curl 2>/dev/null; then return 0; fi
	echo
	echo "Neither wget nor curl is installed; one is required to download EasyRSA."
	read -rp "Install wget and ca-certificates now? [y/N]: " response
	case "$response" in [yY]|[yY][eE][sS]) ;; *) abort_and_exit ;; esac
	case "$os" in
		ubuntu|debian) export DEBIAN_FRONTEND=noninteractive; apt-get update && apt-get install -y wget ca-certificates || exiterr2 ;;
		openSUSE) zypper --non-interactive install wget ca-certificates || exiterr4 ;;
		fedora|amzn) dnf install -y wget ca-certificates || exiterr5 ;;
		*) yum -y install wget ca-certificates || exiterr3 ;;
	esac
}

install_iproute() {
	if hash ip 2>/dev/null && hash ss 2>/dev/null; then return 0; fi
	echo
	echo "The iproute utilities (ip and ss) are required for address detection, subnet checks and port conflict checks."
	read -rp "Install the required iproute package now? [y/N]: " response
	case "$response" in [yY]|[yY][eE][sS]) ;; *) abort_and_exit ;; esac
	case "$os" in
		ubuntu|debian) export DEBIAN_FRONTEND=noninteractive; apt-get update && apt-get install -y iproute2 || exiterr2 ;;
		openSUSE) zypper --non-interactive install iproute2 || exiterr4 ;;
		fedora|amzn) dnf install -y iproute || exiterr5 ;;
		*) yum -y install iproute || exiterr3 ;;
	esac
}

show_header() {
cat <<'EOF'

OpenVPN Personal Manager
https://github.com/meisamvalas/openvpn-install
EOF
}

show_header2() {
cat <<'EOF'

Welcome to OpenVPN Personal Manager
Maintained by Valas
GitHub: https://github.com/meisamvalas/openvpn-install

EOF
}

show_header3() {
cat <<'EOF'

Maintained and extended by Valas.
Original work and copyright:
Copyright (c) 2022-2026 Lin Song
Copyright (c) 2013-2023 Nyr
EOF
}

show_usage() {
	if [ -n "$1" ]; then echo "Error: $1" >&2; fi
	show_header
	show_header3
cat 1>&2 <<EOF

Usage: bash $0 [options]

Client management options:
  --addclient NAME       add a new client
  --exportclient NAME    export an existing client's configuration
  --listclients          list existing clients
  --revokeclient NAME    revoke a client (confirmation required)
  --changeport PORT      change the OpenVPN listening port
  --uninstall            remove OpenVPN (confirmation required)
  --yes                  bypass confirmation with --revokeclient/--uninstall only
  -h, --help             show this help message

Installation:
  Run without arguments. Installation is always interactive: select the server
  address, protocol, port, DNS and first client name, review the summary, then
  explicitly confirm before system changes begin.
EOF
	if [ -n "$1" ]; then exit 1; fi
	exit 0
}

show_welcome() {
	if [ "$auto" = 0 ]; then
		show_header2
		echo 'I need to ask you a few questions before starting setup.'
		echo 'You can use the default options and just press enter if you are OK with them.'
	else
		show_header
		op_text=default
		if [ -n "$listen_addr" ] || [ -n "$server_addr" ] || [ -n "$server_proto" ] \
			|| [ -n "$server_port" ] || [ -n "$first_client_name" ] || [ -n "$dns1" ]; then
			op_text=custom
		fi
		echo
		echo "Starting OpenVPN setup using $op_text options."
	fi
}

show_dns_name_note() {
cat <<EOF

Note: Make sure this DNS name '$1'
      resolves to the IPv4 address of this server.
EOF
}

enter_server_address() {
	echo
	echo "Recommendation: use a stable DNS name if the server public IP may change."
	echo "Do you want OpenVPN clients to connect to this server using a DNS name,"
	printf "e.g. vpn.example.com, instead of its IP address? [y/N] "
	read -r response
	case $response in
		[yY][eE][sS]|[yY])
			use_dns_name=1
			echo
			;;
		*)
			use_dns_name=0
			;;
	esac
	if [ "$use_dns_name" = 1 ]; then
		read -rp "Enter the DNS name of this VPN server: " server_addr_i
		until check_dns_name "$server_addr_i"; do
			echo "Invalid DNS name. You must enter a fully qualified domain name (FQDN)."
			read -rp "Enter the DNS name of this VPN server: " server_addr_i
		done
		detect_ip
		public_ip="$server_addr_i"
		show_dns_name_note "$public_ip"
	else
		detect_ip
		check_nat_ip
	fi
}

fetch_public_ip() {
	local ip_addr="" ip_url="$1"
	if hash wget 2>/dev/null \
	&& ip_addr=$(wget -T 10 -t 1 -4 --max-redirect=0 -qO- "$ip_url" 2>/dev/null); then
		ip_addr=${ip_addr%$'\r'}
		if [[ "$ip_addr" != *$'\n'* && "$ip_addr" != *$'\r'* ]] && check_ip "$ip_addr"; then
			printf '%s' "$ip_addr"
			return 0
		fi
	fi
	if hash curl 2>/dev/null \
	&& ip_addr=$(curl -q -m 10 -4fsS "$ip_url" 2>/dev/null); then
		ip_addr=${ip_addr%$'\r'}
		if [[ "$ip_addr" != *$'\n'* && "$ip_addr" != *$'\r'* ]] && check_ip "$ip_addr"; then
			printf '%s' "$ip_addr"
			return 0
		fi
	fi
	return 1
}

find_public_ip() {
	get_public_ip=$(fetch_public_ip "https://ipv4.icanhazip.com") || get_public_ip=""
	if ! check_ip "$get_public_ip"; then
		get_public_ip=$(fetch_public_ip "https://api.ipify.org") || get_public_ip=""
	fi
}

detect_ip() {
	# If system has a single IPv4, it is selected automatically.
	if [[ $(ip -4 addr | grep inet | grep -vEc '127(\.[0-9]{1,3}){3}') -eq 1 ]]; then
		ip=$(ip -4 addr | grep inet | grep -vE '127(\.[0-9]{1,3}){3}' | cut -d '/' -f 1 | grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}')
	else
		# Use the IP address on the default route
		ip=$(ip -4 route get 1 | sed 's/ uid .*//' | awk '{print $NF;exit}' 2>/dev/null)
		if ! check_ip "$ip"; then
			find_public_ip
			ip_match=0
			if [ -n "$get_public_ip" ]; then
				ip_list=$(ip -4 addr | grep inet | grep -vE '127(\.[0-9]{1,3}){3}' | cut -d '/' -f 1 | grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}')
				while IFS= read -r line; do
					if [ "$line" = "$get_public_ip" ]; then
						ip_match=1
						ip="$line"
					fi
				done <<< "$ip_list"
			fi
			if [ "$ip_match" = 0 ]; then
				if [ "$auto" = 0 ]; then
					echo
					echo "Which IPv4 address should be used?"
					num_of_ip=$(ip -4 addr | grep inet | grep -vEc '127(\.[0-9]{1,3}){3}')
					ip -4 addr | grep inet | grep -vE '127(\.[0-9]{1,3}){3}' | cut -d '/' -f 1 | grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}' | nl -s ') '
					read -rp "IPv4 address [1]: " ip_num
					until [[ -z "$ip_num" || "$ip_num" =~ ^[0-9]+$ && "$ip_num" -le "$num_of_ip" ]]; do
						echo "$ip_num: invalid selection."
						read -rp "IPv4 address [1]: " ip_num
					done
					[[ -z "$ip_num" ]] && ip_num=1
				else
					ip_num=1
				fi
				ip=$(ip -4 addr | grep inet | grep -vE '127(\.[0-9]{1,3}){3}' | cut -d '/' -f 1 | grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}' | sed -n "$ip_num"p)
			fi
		fi
	fi
	if ! check_ip "$ip"; then
		echo "Error: Could not detect this server's IP address." >&2
		echo "Abort. No changes were made." >&2
		exit 1
	fi
}

ipv4_to_int() {
	local a b c d
	IFS=. read -r a b c d <<< "$1"
	[[ "$a" =~ ^[0-9]{1,3}$ && "$b" =~ ^[0-9]{1,3}$ && "$c" =~ ^[0-9]{1,3}$ && "$d" =~ ^[0-9]{1,3}$ ]] || return 1
	(( a <= 255 && b <= 255 && c <= 255 && d <= 255 )) || return 1
	printf '%s' "$(( (10#$a << 24) | (10#$b << 16) | (10#$c << 8) | 10#$d ))"
}

cidr_info() {
	local cidr="$1" address prefix value mask start end
	[[ "$cidr" =~ ^([0-9]{1,3}[.]){3}[0-9]{1,3}/([0-9]{1,2})$ ]] || return 1
	address="${cidr%/*}"; prefix="${cidr##*/}"
	[[ "$prefix" =~ ^[0-9]+$ ]] || return 1
	prefix=$((10#$prefix))
	(( prefix >= 0 && prefix <= 32 )) || return 1
	value=$(ipv4_to_int "$address") || return 1
	mask=$(( (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF ))
	start=$(( value & mask ))
	(( value == start )) || return 1
	end=$(( start | (0xFFFFFFFF ^ mask) ))
	CIDR_START=$start; CIDR_END=$end
	CIDR_NETWORK="$(( (start >> 24) & 255 )).$(( (start >> 16) & 255 )).$(( (start >> 8) & 255 )).$(( start & 255 ))"
	CIDR_NETMASK="$(( (mask >> 24) & 255 )).$(( (mask >> 16) & 255 )).$(( (mask >> 8) & 255 )).$(( mask & 255 ))"
}

is_private_vpn_network() {
	local value prefix="${1##*/}"
	[[ "$prefix" =~ ^[0-9]+$ ]] || return 1
	prefix=$((10#$prefix))
	(( prefix >= 16 && prefix <= 29 )) || return 1
	cidr_info "$1" || return 1
	value=$CIDR_START
	(( (value >= 0x0A000000 && value <= 0x0AFFFFFF) ||
	   (value >= 0xAC100000 && value <= 0xAC1FFFFF) ||
	   (value >= 0xC0A80000 && value <= 0xC0A8FFFF) ||
	   (value >= 0x64400000 && value <= 0x647FFFFF) ))
}

mask_to_prefix() {
	local mask="$1" value bit prefix=0 zero_seen=0
	value=$(ipv4_to_int "$mask") || return 1
	for ((bit=31; bit>=0; bit--)); do
		if (( (value >> bit) & 1 )); then
			(( zero_seen == 0 )) || return 1
			prefix=$((prefix + 1))
		else
			zero_seen=1
		fi
	done
	(( prefix >= 0 && prefix <= 32 )) || return 1
	printf '%s' "$prefix"
}

load_installed_settings() {
	[ -f "$OVPN_CONF" ] || return 0
	local server_net server_mask prefix tcp_net tcp_mask tcp_port tcp_proto
	read -r server_net server_mask < <(awk '$1 == "server" {print $2, $3; exit}' "$OVPN_CONF")
	[ -n "$server_net" ] && [ -n "$server_mask" ] || { echo "Missing IPv4 server network in $OVPN_CONF" >&2; return 1; }
	prefix=$(mask_to_prefix "$server_mask") || { echo "Unsupported existing IPv4 subnet mask: $server_mask" >&2; return 1; }
	vpn_cidr="$server_net/$prefix"; vpn_network="$server_net"; vpn_netmask="$server_mask"
	port=$(awk '$1 == "port" {print $2; exit}' "$OVPN_CONF")
	protocol=$(awk '$1 == "proto" {print $2; exit}' "$OVPN_CONF")
	[ "$protocol" != "tcp-server" ] || protocol=tcp
	[[ "$port" =~ ^[0-9]+$ && "$port" -ge 1 && "$port" -le 65535 ]] || { echo "Invalid installed OpenVPN port." >&2; return 1; }
	case "$protocol" in udp|tcp) ;; *) echo "Unsupported installed OpenVPN protocol: $protocol" >&2; return 1 ;; esac
	if [ -f /etc/openvpn/server/server-tcp.conf ]; then
		read -r tcp_net tcp_mask < <(awk '$1 == "server" {print $2, $3; exit}' /etc/openvpn/server/server-tcp.conf)
		[ -n "$tcp_net" ] && [ -n "$tcp_mask" ] || { echo "Missing TCP server network configuration." >&2; return 1; }
		prefix=$(mask_to_prefix "$tcp_mask") || { echo "Unsupported existing TCP subnet mask: $tcp_mask" >&2; return 1; }
		tcp_cidr="$tcp_net/$prefix"; tcp_network="$tcp_net"; tcp_netmask="$tcp_mask"
		tcp_port=$(awk '$1 == "port" {print $2; exit}' /etc/openvpn/server/server-tcp.conf)
		tcp_proto=$(awk '$1 == "proto" {print $2; exit}' /etc/openvpn/server/server-tcp.conf)
		[ "$protocol" = udp ] && [ "$tcp_port" = "$port" ] && [ "$tcp_proto" = "tcp-server" ] || {
			echo "UDP/TCP server configurations use inconsistent ports or protocols." >&2
			return 1
		}
		protocol=both
	else
		tcp_cidr=""; tcp_network=""; tcp_netmask=""
	fi
	ip=$(awk '$1 == "local" {print $2; exit}' "$OVPN_CONF")
	if grep -q '^server-ipv6 ' "$OVPN_CONF"; then ip6=enabled; else ip6=""; fi
	if grep -q '^push "redirect-gateway ' "$OVPN_CONF"; then routing_mode=full; else routing_mode=split; fi
}
cidr_overlaps_local_network() {
	local candidate="$1" candidate_start candidate_end route
	cidr_info "$candidate" || return 0
	candidate_start=$CIDR_START; candidate_end=$CIDR_END
	while read -r route; do
		[[ "$route" == */* ]] || continue
		if cidr_info "$route" 2>/dev/null; then
			if (( candidate_start <= CIDR_END && CIDR_START <= candidate_end )); then return 0; fi
		fi
	done < <({ ip -o -4 route show table all 2>/dev/null | awk '$1 != "default" {print $1}'; ip -o -4 addr show 2>/dev/null | awk '{print $4}'; } | sort -u)
	return 1
}

select_subnets() {
	local candidate second_candidate primary_start primary_end
	echo
	echo "Choose the VPN IPv4 subnet (CIDR /16 through /29)."
	echo "Recommendation: ${vpn_cidr} unless it overlaps a LAN, Docker, or existing VPN network."
	read -rp "UDP / primary subnet [${vpn_cidr}]: " candidate
	[ -n "$candidate" ] || candidate=${vpn_cidr}
	until is_private_vpn_network "$candidate" && ! cidr_overlaps_local_network "$candidate"; do
		echo "Invalid, non-canonical, or overlapping network. Choose another unused network."
		read -rp "Primary subnet [${vpn_cidr}]: " candidate
		[ -n "$candidate" ] || candidate=${vpn_cidr}
	done
	vpn_cidr="$candidate"; cidr_info "$vpn_cidr"; vpn_network="$CIDR_NETWORK"; vpn_netmask="$CIDR_NETMASK"
	if [ "$protocol" = "both" ]; then
		echo
		echo "Choose a separate, non-overlapping subnet for the TCP instance."
		echo "Recommendation: ${tcp_cidr}."
		read -rp "TCP subnet [${tcp_cidr}]: " second_candidate
		[ -n "$second_candidate" ] || second_candidate=${tcp_cidr}
		until is_private_vpn_network "$second_candidate" && ! cidr_overlaps_local_network "$second_candidate" && {
			cidr_info "$vpn_cidr"; primary_start=$CIDR_START; primary_end=$CIDR_END
			cidr_info "$second_candidate" && ! (( CIDR_START <= primary_end && primary_start <= CIDR_END ))
		}; do
			echo "Invalid or overlapping TCP network. Choose another unused network."
			read -rp "TCP subnet [${tcp_cidr}]: " second_candidate
			[ -n "$second_candidate" ] || second_candidate=${tcp_cidr}
		done
		tcp_cidr="$second_candidate"; cidr_info "$tcp_cidr"; tcp_network="$CIDR_NETWORK"; tcp_netmask="$CIDR_NETMASK"
	else
		tcp_cidr=""; tcp_network=""; tcp_netmask=""
	fi
}

check_nat_ip() {
	# If $ip is a private IP address, the server must be behind NAT
	if check_pvt_ip "$ip"; then
		find_public_ip
		if ! check_ip "$get_public_ip"; then
			if [ "$auto" = 0 ]; then
				echo
				echo "This server is behind NAT. What is the public IPv4 address?"
				read -rp "Public IPv4 address: " public_ip
				until check_ip "$public_ip"; do
					echo "Invalid input."
					read -rp "Public IPv4 address: " public_ip
				done
			else
				echo "Error: Could not detect this server's public IP." >&2
				echo "Abort. No changes were made." >&2
				exit 1
			fi
		else
			public_ip="$get_public_ip"
		fi
	fi
}

show_config() {
	local display_address="$ip"
	[ -z "$public_ip" ] || display_address="$public_ip"
	echo
	echo "Review installation settings:"
	echo "  Server address : $display_address"
	echo "  Protocol       : $protocol"
	echo "  Port           : $port"
	case "$dns" in
		1) echo "  Client DNS     : Current system resolvers" ;;
		2) echo "  Client DNS     : Google Public DNS (8.8.8.8, 8.8.4.4)" ;;
		3) echo "  Client DNS     : Cloudflare DNS (1.1.1.1, 1.0.0.1)" ;;
		4) echo "  Client DNS     : OpenDNS" ;;
		5) echo "  Client DNS     : Quad9" ;;
		6) echo "  Client DNS     : AdGuard DNS" ;;
		7) echo "  Client DNS     : $dns1, $dns2" ;;
	esac
	echo "  First client   : $client"
	echo "  Certificate    : ${cert_days:-825} days"
	echo "  Password policy: min ${password_min_length:-12} chars; ${auth_attempt_limit:-5} failures / $(( ${auth_lockout_seconds:-900} / 60 )) min lockout"
	echo "  First client limit: ${first_client_limit:-1} simultaneous connection(s)"
	echo "  Security       : AES-256-GCM, TLS 1.2+, tls-crypt"
	if [ "$first_client_auth" = 1 ]; then echo "  Client auth    : Certificate + username/password"; else echo "  Client auth    : Certificate only"; fi
	echo "  Routing mode   : ${routing_mode:-full} tunnel"
	if [ "$protocol" = "both" ]; then echo "  Tunnel networks: UDP $vpn_cidr, TCP $tcp_cidr"; else echo "  Tunnel network : $vpn_cidr"; fi
}

detect_ipv6() {
	ip6=""
	if [[ $(ip -6 addr | grep -c 'inet6 [23]') -ne 0 ]]; then
		ip6=$(ip -6 addr | grep 'inet6 [23]' | cut -d '/' -f 1 | grep -oE '([0-9a-fA-F]{0,4}:){1,7}[0-9a-fA-F]{0,4}' | sed -n 1p)
	fi
}

select_protocol() {
	if [ "$auto" = 0 ]; then
		echo
		echo "Which protocol should OpenVPN use?"
		echo "   1) UDP (recommended)"
		echo "   2) TCP"
		echo "   3) Both UDP and TCP"
		read -rp "Protocol [1]: " protocol_choice
		until [[ -z "$protocol_choice" || "$protocol_choice" =~ ^[123]$ ]]; do
			echo "$protocol_choice: invalid selection."
			read -rp "Protocol [1]: " protocol_choice
		done
		case "$protocol_choice" in
			1|"") protocol=udp ;;
			2) protocol=tcp ;;
			3) protocol=both ;;
		esac
	else
		[ -n "$server_proto" ] && protocol="$server_proto" || protocol=udp
	fi
}

port_is_available() {
	local transport socket_output
	command -v ss >/dev/null 2>&1 || {
		echo "Cannot verify port availability because the 'ss' command is unavailable." >&2
		return 1
	}
	for transport in $([ "$protocol" = "both" ] && echo "udp tcp" || echo "$protocol"); do
		case "$transport" in
			udp) socket_output=$(ss -H -lun 2>/dev/null) || return 1 ;;
			tcp) socket_output=$(ss -H -ltn 2>/dev/null) || return 1 ;;
			*) echo "Unsupported transport protocol: $transport" >&2; return 1 ;;
		esac
		if printf '%s\n' "$socket_output" | awk -v p="$port" '
			{
				local_endpoint=$4
				sub(/^.*:/, "", local_endpoint)
				if (local_endpoint == p) found=1
			}
			END { exit !found }
		'; then
			echo "Port $port/$transport is already in use."
			return 1
		fi
	done
	return 0
}

select_port() {
	if [ "$auto" = 0 ]; then
		echo
		echo "Which port should OpenVPN listen on?"
		echo "Recommendation: 1194; choose an unused port allowed by your provider firewall."
		read -rp "Port [1194]: " port
		[[ -z "$port" ]] && port=1194
		until [[ "$port" =~ ^[0-9]+$ && "$port" -ge 1 && "$port" -le 65535 ]]; do
			echo "$port: invalid port."
			read -rp "Port [1194]: " port
			[[ -z "$port" ]] && port=1194
		done
		until port_is_available; do
			read -rp "Choose another port (1-65535): " port
			until [[ "$port" =~ ^[0-9]+$ && "$port" -ge 1 && "$port" -le 65535 ]]; do
				echo "Invalid port."
				read -rp "Choose another port (1-65535): " port
			done
		done
	else
		[ -n "$server_port" ] && port="$server_port" || port=1194
		port_is_available || exiterr "Requested port $port is already in use."
	fi
}

enter_custom_dns() {
	read -rp "Enter primary DNS server: " dns1
	until check_ip "$dns1"; do
		echo "Invalid DNS server."
		read -rp "Enter primary DNS server: " dns1
	done
	read -rp "Enter secondary DNS server (Enter to skip): " dns2
	until [ -z "$dns2" ] || check_ip "$dns2"; do
		echo "Invalid DNS server."
		read -rp "Enter secondary DNS server (Enter to skip): " dns2
	done
}

select_certificate_validity() {
	if [ "$auto" = 0 ]; then
		echo
		echo "Certificate lifetime for the server and first client:"
		echo "Recommendation: 825 days (about 27 months) for server and client certificate rotation."
		read -rp "Validity in days [825]: " cert_days
		[[ -z "$cert_days" ]] && cert_days=825
		until [[ "$cert_days" =~ ^[0-9]+$ && "$cert_days" -ge 30 && "$cert_days" -le 36500 ]]; do
			echo "Enter a whole number from 30 to 36500."
			read -rp "Validity in days [825]: " cert_days
			[[ -z "$cert_days" ]] && cert_days=825
		done
	else
		cert_days=825
	fi
}

select_routing_mode() {
	if [ "$auto" = 0 ]; then
		echo
		echo "How should VPN traffic be routed?"
		echo "   1) Full tunnel (recommended): route all client internet traffic through VPN"
		echo "   2) Split tunnel: only route traffic to VPN networks"
		read -rp "Routing mode [1]: " routing_choice
		until [[ -z "$routing_choice" || "$routing_choice" =~ ^[12]$ ]]; do
			echo "Invalid selection."
			read -rp "Routing mode [1]: " routing_choice
		done
		[ "$routing_choice" = 2 ] && routing_mode=split || routing_mode=full
	else
		routing_mode=full
	fi
}

select_dns() {
	if [ "$auto" = 0 ]; then
		echo
		echo "Select a DNS server for the clients:"
		echo "Recommendation: Cloudflare for a privacy-focused public resolver; choose system resolvers for private DNS zones."
		echo "   1) Current system resolvers"
		echo "   2) Google Public DNS"
		echo "   3) Cloudflare DNS"
		echo "   4) OpenDNS"
		echo "   5) Quad9"
		echo "   6) AdGuard DNS"
		echo "   7) Custom"
		read -rp "DNS server [2]: " dns
		until [[ -z "$dns" || "$dns" =~ ^[1-7]$ ]]; do
			echo "$dns: invalid selection."
			read -rp "DNS server [2]: " dns
		done
	else
		dns=2
	fi
	[ -n "$dns" ] || dns=2
	if [ "$dns" = 7 ]; then
		enter_custom_dns
	fi
}

select_auth_policy() {
	password_min_length=12
	auth_attempt_limit=5
	auth_lockout_seconds=900
	if [ "$auto" = 0 ]; then
		echo
		echo "Authentication security policy."
		echo "Recommendation: minimum 12-character passwords, 5 failed attempts, 15-minute lockout."
		read -rp "Minimum password length [12] (12-64): " password_min_length
		[ -n "$password_min_length" ] || password_min_length=12
		until [[ "$password_min_length" =~ ^[0-9]+$ && "$password_min_length" -ge 12 && "$password_min_length" -le 64 ]]; do
			echo "Enter a number from 12 to 64."
			read -rp "Minimum password length [12]: " password_min_length
			[ -n "$password_min_length" ] || password_min_length=12
		done
		read -rp "Failed attempts before temporary lockout [5] (1-20): " auth_attempt_limit
		[ -n "$auth_attempt_limit" ] || auth_attempt_limit=5
		until [[ "$auth_attempt_limit" =~ ^[0-9]+$ && "$auth_attempt_limit" -ge 1 && "$auth_attempt_limit" -le 20 ]]; do
			echo "Enter a number from 1 to 20."
			read -rp "Failed attempts before temporary lockout [5]: " auth_attempt_limit
			[ -n "$auth_attempt_limit" ] || auth_attempt_limit=5
		done
		local lockout_minutes
		read -rp "Lockout duration in minutes [15] (1-1440): " lockout_minutes
		[ -n "$lockout_minutes" ] || lockout_minutes=15
		until [[ "$lockout_minutes" =~ ^[0-9]+$ && "$lockout_minutes" -ge 1 && "$lockout_minutes" -le 1440 ]]; do
			echo "Enter a number from 1 to 1440."
			read -rp "Lockout duration in minutes [15]: " lockout_minutes
			[ -n "$lockout_minutes" ] || lockout_minutes=15
		done
		auth_lockout_seconds=$((lockout_minutes * 60))
	fi
}

select_first_client_limit() {
	first_client_limit=1
	if [ "$auto" = 0 ]; then
		echo
		echo "Maximum simultaneous connections for the first client."
		echo "Recommendation: 1 for a single device; choose 2 or more if this client will be used on multiple devices."
		read -rp "Connection limit [1] (1-1000): " first_client_limit
		[ -n "$first_client_limit" ] || first_client_limit=1
		until [[ "$first_client_limit" =~ ^[0-9]+$ && "$first_client_limit" -ge 1 && "$first_client_limit" -le 1000 ]]; do
			echo "Enter a number from 1 to 1000."
			read -rp "Connection limit [1]: " first_client_limit
			[ -n "$first_client_limit" ] || first_client_limit=1
		done
	fi
}

save_auth_policy() {
	local tmp_policy tmp_length backup_policy backup_length
	ensure_client_control_scripts || return 1
	backup_policy=$(mktemp) || return 1
	backup_length=$(mktemp) || { rm -f "$backup_policy"; return 1; }
	cp -p /etc/openvpn/server/auth-lockout-policy "$backup_policy" || { rm -f "$backup_policy" "$backup_length"; return 1; }
	cp -p /etc/openvpn/server/auth-password-min-length "$backup_length" || { rm -f "$backup_policy" "$backup_length"; return 1; }
	tmp_policy=$(mktemp /etc/openvpn/server/auth-lockout-policy.XXXXXX) || { rm -f "$backup_policy" "$backup_length"; return 1; }
	tmp_length=$(mktemp /etc/openvpn/server/auth-password-min-length.XXXXXX) || { rm -f "$tmp_policy" "$backup_policy" "$backup_length"; return 1; }
	printf '%s %s\n' "$auth_attempt_limit" "$auth_lockout_seconds" > "$tmp_policy"
	printf '%s\n' "$password_min_length" > "$tmp_length"
	chown root:"$group_name" "$tmp_policy" "$tmp_length"
	chmod 640 "$tmp_policy" "$tmp_length"
	mv -f "$tmp_policy" /etc/openvpn/server/auth-lockout-policy || { rm -f "$tmp_policy" "$tmp_length" "$backup_policy" "$backup_length"; return 1; }
	if ! mv -f "$tmp_length" /etc/openvpn/server/auth-password-min-length; then
		cp -p "$backup_policy" /etc/openvpn/server/auth-lockout-policy
		rm -f "$tmp_length" "$backup_policy" "$backup_length"
		return 1
	fi
	rm -f "$backup_policy" "$backup_length"
}
save_first_client_limit() {
	local tmp
	ensure_client_control_scripts || return 1
	tmp=$(mktemp "/etc/openvpn/server/client-limits/$client.XXXXXX") || return 1
	printf '%s\n' "$first_client_limit" > "$tmp"
	chown root:"$group_name" "$tmp"; chmod 640 "$tmp"
	mv -f "$tmp" "/etc/openvpn/server/client-limits/$client" || { rm -f "$tmp"; return 1; }
}

select_first_client_auth() {
	first_client_auth=0
	first_client_username=""
	first_client_password=""
	if [ "$auto" = 0 ]; then
		echo
		echo "Authentication for the first client:"
		echo "Recommendation: certificate-only for simpler setup; username/password adds a second factor of knowledge, not MFA."
		read -rp "Require an additional username and password? [y/N]: " auth_choice
		case "$auth_choice" in
			[yY]|[yY][eE][sS])
				first_client_auth=1
				read -rp "Username (1-64 letters, numbers, . _ -): " first_client_username
				until [[ "$first_client_username" =~ ^[A-Za-z0-9_.-]{1,64}$ ]]; do
					echo "Invalid username."
					read -rp "Username: " first_client_username
				done
				read -rsp "Password (minimum ${password_min_length:-12} characters): " first_client_password; echo
				until [ "${#first_client_password}" -ge "${password_min_length:-12}" ]; do
					echo "Use at least ${password_min_length:-12} characters."
					read -rsp "Password: " first_client_password; echo
				done
				local confirm_password
				read -rsp "Confirm password: " confirm_password; echo
				until [ "$first_client_password" = "$confirm_password" ]; do
					echo "Passwords do not match."
					read -rsp "Password (minimum ${password_min_length:-12} characters): " first_client_password; echo
					until [ "${#first_client_password}" -ge "${password_min_length:-12}" ]; do
						echo "Use at least ${password_min_length:-12} characters."
						read -rsp "Password (minimum ${password_min_length:-12} characters): " first_client_password; echo
					done
					read -rsp "Confirm password: " confirm_password; echo
				done
				unset confirm_password
				;;
		esac
	fi
}

save_first_client_auth() {
	[ "$first_client_auth" = 1 ] || return 0
	ensure_client_control_scripts || return 1
	local salt hash tmp
	salt=$(openssl rand -hex 8) || return 1
	hash=$(printf '%s' "$first_client_password" | openssl passwd -6 -salt "$salt" -stdin) || return 1
	unset first_client_password
	tmp=$(mktemp /etc/openvpn/server/client-auth.db.XXXXXX) || return 1
	printf '%s\t%s\t%s\n' "$client" "$first_client_username" "$hash" > "$tmp"
	chown root:"$group_name" "$tmp"; chmod 640 "$tmp"
	mv -f "$tmp" /etc/openvpn/server/client-auth.db
	unset first_client_username
}

enter_first_client_name() {
	if [ "$auto" = 0 ]; then
		echo
		echo "Enter a name for the first client:"
		read -rp "Name [client]: " unsanitized_client
		set_client_name
		[[ -z "$client" ]] && client=client
	else
		if [ -n "$first_client_name" ]; then
			unsanitized_client="$first_client_name"
			set_client_name
		else
			client=client
		fi
	fi
}

show_setup_ready() {
	if [ "$auto" = 0 ]; then
		echo
		echo "OpenVPN installation is ready to begin."
	fi
}

check_firewall() {
	# Install a firewall if firewalld or iptables are not already available
	if ! systemctl is-active --quiet firewalld.service && ! hash iptables 2>/dev/null; then
		if [[ "$os" == "centos" || "$os" == "fedora" || "$os" == "rhel" || "$os" == "amzn" ]]; then
			firewall="firewalld"
		elif [[ "$os" == "openSUSE" ]]; then
			firewall="firewalld"
		elif [[ "$os" == "debian" || "$os" == "ubuntu" ]]; then
			firewall="iptables"
		fi
		if [[ "$firewall" == "firewalld" ]]; then
			# We don't want to silently enable firewalld, so we give a subtle warning
			# If the user continues, firewalld will be installed and enabled during setup
			echo
			echo "Note: firewalld, which is required to manage routing tables, will also be installed."
		fi
	fi
}

abort_and_exit() {
	echo "Abort. No changes were made." >&2
	exit 1
}

confirm_setup() {
	echo
	echo "The installer is ready to make system changes:"
	echo "  - Install OpenVPN and required packages"
	echo "  - Create the server CA, certificates, and first client profile"
	echo "  - Configure OpenVPN services, firewall, and IP forwarding"
	echo "  - Allow the selected protocol/port in your VPS provider firewall or security group"
	read -rp "Continue with installation? [y/N]: " response
	case "$response" in [yY]|[yY][eE][sS]) ;; *) abort_and_exit ;; esac
}

show_start_setup() {
	echo
	echo "Installing OpenVPN, please wait..."
}

disable_limitnproc() {
	# If running inside a container, apply the override to every OpenVPN instance.
	if systemd-detect-virt -cq; then
		local unit_prefix instance
		if [ "$os" = "openSUSE" ]; then unit_prefix="openvpn@"; else unit_prefix="openvpn-server@"; fi
		for instance in server server-tcp; do
			[ "$instance" != "server-tcp" ] || [ -f /etc/openvpn/server/server-tcp.conf ] || continue
			local dropin_dir="/etc/systemd/system/${unit_prefix}${instance}.service.d"
			mkdir -p "$dropin_dir" || return 1
			printf '[Service]\nLimitNPROC=infinity\n' > "$dropin_dir/disable-limitnproc.conf" || return 1
		done
		systemctl daemon-reload || return 1
	fi
}

install_pkgs() {
	if [[ "$os" = "debian" || "$os" = "ubuntu" ]]; then
		export DEBIAN_FRONTEND=noninteractive
		(
			set -x
			apt-get -yqq update || apt-get -yqq update
			apt-get -yqq --no-install-recommends install openvpn >/dev/null
		) || exiterr2
		(
			set -x
			apt-get -yqq install openssl ca-certificates $firewall >/dev/null
		) || exiterr2
	elif [[ "$os" = "centos" ]]; then
		if grep -qs "Amazon Linux release 2 " /etc/system-release; then
			(
				set -x
				amazon-linux-extras install epel -y >/dev/null
			) || exit 1
		else
			(
				set -x
				yum -y -q install epel-release >/dev/null
			) || exiterr3
		fi
		(
			set -x
			yum -y -q install openvpn openssl ca-certificates tar $firewall >/dev/null 2>&1
		) || exiterr3
	elif [[ "$os" = "amzn" ]]; then
		(
			set -x
			dnf install -y openvpn openssl ca-certificates tar $firewall >/dev/null
		) || exiterr5
	elif [[ "$os" = "rhel" ]]; then
		(
			set -x
			yum -y -q install https://dl.fedoraproject.org/pub/epel/epel-release-latest-"$os_version".noarch.rpm >/dev/null
			yum -y -q install openvpn openssl ca-certificates tar $firewall >/dev/null 2>&1
		) || exiterr3
	elif [[ "$os" = "fedora" ]]; then
		(
			set -x
			dnf install -y openvpn openssl ca-certificates tar $firewall >/dev/null
		) || exiterr5
	else
		# Else, OS must be openSUSE
		(
			set -x
			zypper install -y openvpn openssl ca-certificates tar $firewall >/dev/null
		) || exiterr4
	fi
	# If firewalld was just installed, enable it
	if [[ "$firewall" == "firewalld" ]]; then
		(
			set -x
			systemctl enable --now firewalld.service >/dev/null 2>&1
		)
	fi
}

remove_pkgs() {
	if [[ "$os" = "debian" || "$os" = "ubuntu" ]]; then
		(
			set -x
			rm -rf /etc/openvpn/server
			apt-get remove --purge -y openvpn >/dev/null
		)
	elif [[ "$os" = "openSUSE" ]]; then
		(
			set -x
			zypper remove -y openvpn >/dev/null
			rm -rf /etc/openvpn/server
		)
		rm -f /etc/openvpn/ipp.txt
	elif [[ "$os" = "amzn" ]]; then
		(
			set -x
			dnf remove -y openvpn >/dev/null
			rm -rf /etc/openvpn/server
		)
	else
		# Else, OS must be CentOS, RHEL or Fedora
		(
			set -x
			yum -y -q remove openvpn >/dev/null
			rm -rf /etc/openvpn/server
		)
	fi
	# Clean only symlinks created by the openSUSE layout, plus OpenVPN runtime databases.
	find /etc/openvpn -maxdepth 1 -type l -lname '/etc/openvpn/server/*' -delete 2>/dev/null || true
	rm -f /etc/openvpn/ipp.txt /etc/openvpn/ipp-tcp.txt
}

firewalld_add_tracked() {
	local state_file="$1" scope="$2" kind="$3" value="$4"
	local -a scope_args=()
	[ "$scope" != "permanent" ] || scope_args=(--permanent)
	case "$kind" in
		port)
			if ! firewall-cmd -q "${scope_args[@]}" --query-port="$value"; then
				printf '%s\t%s\t%s\n' "$scope" "$kind" "$value" >> "$state_file" || return 1
				firewall-cmd -q "${scope_args[@]}" --add-port="$value" || return 1
			fi
			;;
		source)
			if ! firewall-cmd -q "${scope_args[@]}" --zone=trusted --query-source="$value"; then
				printf '%s\t%s\t%s\n' "$scope" "$kind" "$value" >> "$state_file" || return 1
				firewall-cmd -q "${scope_args[@]}" --zone=trusted --add-source="$value" || return 1
			fi
			;;
		direct4|direct6)
			local family=ipv4
			[ "$kind" != "direct6" ] || family=ipv6
			if ! firewall-cmd -q "${scope_args[@]}" --direct --query-rule "$family" nat POSTROUTING 0 -s "$value" '!' -d "$value" -j MASQUERADE; then
				printf '%s\t%s\t%s\n' "$scope" "$kind" "$value" >> "$state_file" || return 1
				firewall-cmd -q "${scope_args[@]}" --direct --add-rule "$family" nat POSTROUTING 0 -s "$value" '!' -d "$value" -j MASQUERADE || return 1
			fi
			;;
		*) echo "Unknown firewalld rule type: $kind" >&2; return 1 ;;
	esac
}

firewalld_remove_tracked() {
	local state_file="$1" scope kind value family
	local -a scope_args=()
	[ -f "$state_file" ] || return 0
	while IFS=$'\t' read -r scope kind value; do
		[ -n "$scope" ] || continue
		scope_args=()
		[ "$scope" != "permanent" ] || scope_args=(--permanent)
		case "$kind" in
			port) firewall-cmd -q "${scope_args[@]}" --remove-port="$value" || true ;;
			source) firewall-cmd -q "${scope_args[@]}" --zone=trusted --remove-source="$value" || true ;;
			direct4|direct6)
				family=ipv4; [ "$kind" != "direct6" ] || family=ipv6
				firewall-cmd -q "${scope_args[@]}" --direct --remove-rule "$family" nat POSTROUTING 0 -s "$value" '!' -d "$value" -j MASQUERADE || true
				;;
		esac
	done < "$state_file"
	rm -f "$state_file"
}
create_firewall_rules() {
	local tcp_subnet="${tcp_cidr}"
	if systemctl is-active --quiet firewalld.service; then
		local state_file="/etc/openvpn/server/firewalld-added.rules" scope proto
		: > "$state_file" || return 1
		chmod 600 "$state_file" || return 1
		for scope in runtime permanent; do
			if [ "$protocol" = "both" ]; then
				for proto in udp tcp; do firewalld_add_tracked "$state_file" "$scope" port "$port/$proto" || { firewalld_remove_tracked "$state_file"; return 1; }; done
			else
				firewalld_add_tracked "$state_file" "$scope" port "$port/$protocol" || { firewalld_remove_tracked "$state_file"; return 1; }
			fi
			firewalld_add_tracked "$state_file" "$scope" source "$vpn_cidr" || { firewalld_remove_tracked "$state_file"; return 1; }
			firewalld_add_tracked "$state_file" "$scope" direct4 "$vpn_cidr" || { firewalld_remove_tracked "$state_file"; return 1; }
			if [ "$protocol" = "both" ]; then
				firewalld_add_tracked "$state_file" "$scope" source "$tcp_subnet" || { firewalld_remove_tracked "$state_file"; return 1; }
				firewalld_add_tracked "$state_file" "$scope" direct4 "$tcp_subnet" || { firewalld_remove_tracked "$state_file"; return 1; }
			fi
			if [[ -n "$ip6" ]]; then
				firewalld_add_tracked "$state_file" "$scope" source "fddd:1194:1194:1194::/64" || { firewalld_remove_tracked "$state_file"; return 1; }
				firewalld_add_tracked "$state_file" "$scope" direct6 "fddd:1194:1194:1194::/64" || { firewalld_remove_tracked "$state_file"; return 1; }
			fi
		done
	else
		local iptables_path ip6tables_path
		iptables_path=$(command -v iptables)
		ip6tables_path=$(command -v ip6tables)
		if [[ $(systemd-detect-virt) == "openvz" ]] && readlink -f "$(command -v iptables)" | grep -q "nft" && hash iptables-legacy 2>/dev/null; then
			iptables_path=$(command -v iptables-legacy)
			ip6tables_path=$(command -v ip6tables-legacy)
		fi
		cat > /etc/systemd/system/openvpn-iptables.service <<EOF
[Unit]
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=$iptables_path -w 5 -t nat -A POSTROUTING -s ${vpn_cidr} ! -d ${vpn_cidr} -j MASQUERADE
ExecStart=$iptables_path -w 5 -I INPUT -p $([ "$protocol" = "both" ] && echo udp || echo "$protocol") --dport $port -j ACCEPT
ExecStart=$iptables_path -w 5 -I FORWARD -s ${vpn_cidr} -j ACCEPT
ExecStart=$iptables_path -w 5 -I FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT
ExecStop=$iptables_path -w 5 -t nat -D POSTROUTING -s ${vpn_cidr} ! -d ${vpn_cidr} -j MASQUERADE
ExecStop=$iptables_path -w 5 -D INPUT -p $([ "$protocol" = "both" ] && echo udp || echo "$protocol") --dport $port -j ACCEPT
ExecStop=$iptables_path -w 5 -D FORWARD -s ${vpn_cidr} -j ACCEPT
ExecStop=$iptables_path -w 5 -D FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT
EOF
		if [ "$protocol" = "both" ]; then
			cat >> /etc/systemd/system/openvpn-iptables.service <<EOF
ExecStart=$iptables_path -w 5 -I INPUT -p tcp --dport $port -j ACCEPT
ExecStart=$iptables_path -w 5 -t nat -A POSTROUTING -s ${tcp_cidr} ! -d ${tcp_cidr} -j MASQUERADE
ExecStart=$iptables_path -w 5 -I FORWARD -s ${tcp_cidr} -j ACCEPT
ExecStop=$iptables_path -w 5 -D INPUT -p tcp --dport $port -j ACCEPT
ExecStop=$iptables_path -w 5 -t nat -D POSTROUTING -s ${tcp_cidr} ! -d ${tcp_cidr} -j MASQUERADE
ExecStop=$iptables_path -w 5 -D FORWARD -s ${tcp_cidr} -j ACCEPT
EOF
		fi
		if [[ -n "$ip6" ]]; then
			cat >> /etc/systemd/system/openvpn-iptables.service <<EOF
ExecStart=$ip6tables_path -w 5 -t nat -A POSTROUTING -s fddd:1194:1194:1194::/64 ! -d fddd:1194:1194:1194::/64 -j MASQUERADE
ExecStart=$ip6tables_path -w 5 -I FORWARD -s fddd:1194:1194:1194::/64 -j ACCEPT
ExecStart=$ip6tables_path -w 5 -I FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT
ExecStop=$ip6tables_path -w 5 -t nat -D POSTROUTING -s fddd:1194:1194:1194::/64 ! -d fddd:1194:1194:1194::/64 -j MASQUERADE
ExecStop=$ip6tables_path -w 5 -D FORWARD -s fddd:1194:1194:1194::/64 -j ACCEPT
ExecStop=$ip6tables_path -w 5 -D FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT
EOF
		fi
		echo "RemainAfterExit=yes
[Install]
WantedBy=multi-user.target" >> /etc/systemd/system/openvpn-iptables.service
		systemctl enable --now openvpn-iptables.service >/dev/null 2>&1 || return 1
	fi
}

remove_firewall_rules() {
	local port protocol tcp_subnet="${tcp_cidr}"
	port=$(awk '$1 == "port" {print $2; exit}' "$OVPN_CONF")
	protocol=$(awk '$1 == "proto" {print $2; exit}' "$OVPN_CONF")
	[ "$protocol" != "tcp-server" ] || protocol=tcp
	[ ! -f /etc/openvpn/server/server-tcp.conf ] || protocol=both
	if systemctl is-active --quiet firewalld.service; then
		local state_file="/etc/openvpn/server/firewalld-added.rules"
		if [ -f "$state_file" ]; then
			firewalld_remove_tracked "$state_file"
		else
			# Compatibility with versions that did not track pre-existing rules.
	if [ "$protocol" = "both" ]; then
			for proto in udp tcp; do
				firewall-cmd -q --remove-port="$port"/"$proto"
				firewall-cmd -q --permanent --remove-port="$port"/"$proto"
			done
			firewall-cmd -q --zone=trusted --remove-source="$tcp_subnet"
			firewall-cmd -q --permanent --zone=trusted --remove-source="$tcp_subnet"
			firewall-cmd -q --direct --remove-rule ipv4 nat POSTROUTING 0 -s "$tcp_subnet" ! -d "$tcp_subnet" -j MASQUERADE
			firewall-cmd -q --permanent --direct --remove-rule ipv4 nat POSTROUTING 0 -s "$tcp_subnet" ! -d "$tcp_subnet" -j MASQUERADE
		else
			firewall-cmd -q --remove-port="$port"/"$protocol"
			firewall-cmd -q --permanent --remove-port="$port"/"$protocol"
		fi
		firewall-cmd -q --zone=trusted --remove-source=${vpn_cidr}
		firewall-cmd -q --permanent --zone=trusted --remove-source=${vpn_cidr}
		firewall-cmd -q --direct --remove-rule ipv4 nat POSTROUTING 0 -s ${vpn_cidr} ! -d ${vpn_cidr} -j MASQUERADE
		firewall-cmd -q --permanent --direct --remove-rule ipv4 nat POSTROUTING 0 -s ${vpn_cidr} ! -d ${vpn_cidr} -j MASQUERADE
		if grep -qs "server-ipv6" "$OVPN_CONF"; then
			firewall-cmd -q --zone=trusted --remove-source=fddd:1194:1194:1194::/64
			firewall-cmd -q --permanent --zone=trusted --remove-source=fddd:1194:1194:1194::/64
			firewall-cmd -q --direct --remove-rule ipv6 nat POSTROUTING 0 -s fddd:1194:1194:1194::/64 ! -d fddd:1194:1194:1194::/64 -j MASQUERADE
			firewall-cmd -q --permanent --direct --remove-rule ipv6 nat POSTROUTING 0 -s fddd:1194:1194:1194::/64 ! -d fddd:1194:1194:1194::/64 -j MASQUERADE
		fi
		fi
	else
		systemctl disable --now openvpn-iptables.service
		rm -f /etc/systemd/system/openvpn-iptables.service
	fi
	if sestatus 2>/dev/null | grep "Current mode" | grep -q "enforcing" && [[ "$port" != 1194 ]]; then
		if [ "$protocol" = "both" ]; then
			semanage port -d -t openvpn_port_t -p udp "$port" 2>/dev/null || true
			semanage port -d -t openvpn_port_t -p tcp "$port" 2>/dev/null || true
		else
			semanage port -d -t openvpn_port_t -p "$protocol" "$port"
		fi
	fi
}

install_easyrsa() {
	# Get easy-rsa
	easy_rsa_url='https://github.com/OpenVPN/easy-rsa/releases/download/v3.2.7/EasyRSA-3.2.7.tgz'
	mkdir -p /etc/openvpn/server/easy-rsa/
	{ wget -t 3 -T 30 -qO- "$easy_rsa_url" 2>/dev/null || curl -m 30 -sL "$easy_rsa_url" ; } | tar xz -C /etc/openvpn/server/easy-rsa/ --strip-components 1 2>/dev/null
	if [ ! -f /etc/openvpn/server/easy-rsa/easyrsa ]; then
		exiterr "Failed to download EasyRSA from $easy_rsa_url."
	fi
	chown -R root:root /etc/openvpn/server/easy-rsa/
}

create_pki_and_certs() {
	cd /etc/openvpn/server/easy-rsa/ || exit 1
	printf '%s\n' "$cert_days" > /etc/openvpn/server/cert-validity-days || exiterr "Could not persist certificate lifetime."
	chmod 600 /etc/openvpn/server/cert-validity-days || exiterr "Could not protect certificate lifetime settings."
	(
		set -x
		# Create the PKI, set up the CA and the server and client certificates
		set -e
		./easyrsa --batch init-pki >/dev/null
		./easyrsa --batch build-ca nopass >/dev/null 2>&1
		./easyrsa --batch --days="$cert_days" build-server-full server nopass >/dev/null 2>&1
		./easyrsa --batch --days="$cert_days" build-client-full "$client" nopass >/dev/null 2>&1
		./easyrsa --batch --days="$cert_days" gen-crl >/dev/null 2>&1
	) || exiterr "Could not generate the CA, server/client certificates or CRL."
	# Move the stuff we need
	cp pki/ca.crt pki/private/ca.key pki/issued/server.crt pki/private/server.key pki/crl.pem /etc/openvpn/server || exiterr "Could not install generated PKI files."
	# CRL is read with each client connection, while OpenVPN is dropped to nobody
	chown nobody:"$group_name" /etc/openvpn/server/crl.pem || exiterr "Could not set CRL permissions."
	# Without +x in the directory, OpenVPN can't run a stat() on the CRL file
	chmod o+x /etc/openvpn/server/ || exiterr "Could not set OpenVPN directory permissions."
	(
		set -x
		# Generate key for tls-crypt
		openvpn --genkey --secret /etc/openvpn/server/tc.key >/dev/null || exit 1
	) || exiterr "Could not generate the tls-crypt key."
	# Create the DH parameters file using the predefined ffdhe2048 group
	echo '-----BEGIN DH PARAMETERS-----
MIIBCAKCAQEA//////////+t+FRYortKmq/cViAnPTzx2LnFg84tNpWp4TZBFGQz
+8yTnc4kmz75fS/jY2MMddj2gbICrsRhetPfHtXV/WVhJDP1H18GbtCFY2VVPe0a
87VXE15/V8k1mE8McODmi3fipona8+/och3xWKE2rec1MKzKT0g6eXq8CrGCsyT7
YdEIqUuyyOP7uWrat2DX9GgdT0Kj3jlN9K5W7edjcrsZCwenyO4KbXCeAvzhzffi
7MA0BM0oNC9hkXL+nOmFg/+OTxIy7vKBg8P+OxtMb61zO7X8vC7CIAXFjvGDfRaD
ssbzSibBsu/6iGtCOGEoXJf//////////wIBAg==
-----END DH PARAMETERS-----' > /etc/openvpn/server/dh.pem || exiterr "Could not write Diffie-Hellman parameters."
}

create_dns_config() {
	local resolv_conf line found=0
	case "$dns" in
		1)
			if grep '^nameserver' /etc/resolv.conf 2>/dev/null | grep -qv '127.0.0.53'; then
				resolv_conf="/etc/resolv.conf"
			else
				resolv_conf="/run/systemd/resolve/resolv.conf"
			fi
			[ -r "$resolv_conf" ] || resolv_conf="/etc/resolv.conf"
			if [ -r "$resolv_conf" ]; then
				while IFS= read -r line; do
					if check_ip "$line" && [ "$line" != "127.0.0.53" ]; then
						echo "push \"dhcp-option DNS $line\"" >> "$OVPN_CONF"
						found=1
					fi
				done < <(awk '$1 == "nameserver" {print $2}' "$resolv_conf")
			fi
			if [ "$found" = 0 ]; then
				echo 'push "dhcp-option DNS 1.1.1.1"' >> "$OVPN_CONF"
				echo "System resolvers were unavailable; using Cloudflare DNS fallback."
			fi
		;;
		2|"")
			echo 'push "dhcp-option DNS 8.8.8.8"' >> "$OVPN_CONF"
			echo 'push "dhcp-option DNS 8.8.4.4"' >> "$OVPN_CONF"
		;;
		3)
			echo 'push "dhcp-option DNS 1.1.1.1"' >> "$OVPN_CONF"
			echo 'push "dhcp-option DNS 1.0.0.1"' >> "$OVPN_CONF"
		;;
		4)
			echo 'push "dhcp-option DNS 208.67.222.222"' >> "$OVPN_CONF"
			echo 'push "dhcp-option DNS 208.67.220.220"' >> "$OVPN_CONF"
		;;
		5)
			echo 'push "dhcp-option DNS 9.9.9.9"' >> "$OVPN_CONF"
			echo 'push "dhcp-option DNS 149.112.112.112"' >> "$OVPN_CONF"
		;;
		6)
			echo 'push "dhcp-option DNS 94.140.14.14"' >> "$OVPN_CONF"
			echo 'push "dhcp-option DNS 94.140.15.15"' >> "$OVPN_CONF"
		;;
		7)
			echo "push \"dhcp-option DNS $dns1\"" >> "$OVPN_CONF"
			if [ -n "$dns2" ]; then echo "push \"dhcp-option DNS $dns2\"" >> "$OVPN_CONF"; fi
		;;
		*) return 1 ;;
	esac
}
client_auth_enabled() {
	[ -f /etc/openvpn/server/client-auth.db ] &&
	awk -F '\t' -v cn="$1" '$1 == cn { found=1 } END { exit !found }' /etc/openvpn/server/client-auth.db
}

ensure_client_control_scripts() {
	local base="/etc/openvpn/server"
	mkdir -p "$base/client-limit-state" "$base/client-limits" "$base/auth-failures" "$base/auth-success"
	chown root:"$group_name" "$base/client-limit-state" "$base/client-limits" "$base/auth-failures" "$base/auth-success"
	chmod 2770 "$base/client-limit-state" "$base/client-limits" "$base/auth-failures" "$base/auth-success"
	if [ ! -s "$base/auth-lockout-policy" ]; then printf '5 900\n' > "$base/auth-lockout-policy"; fi
	if [ ! -s "$base/auth-password-min-length" ]; then printf '12\n' > "$base/auth-password-min-length"; fi
	[ -f "$base/client-auth.db" ] || : > "$base/client-auth.db"
	chown root:"$group_name" "$base/auth-lockout-policy" "$base/auth-password-min-length" "$base/client-auth.db"
	chmod 640 "$base/auth-lockout-policy" "$base/auth-password-min-length"
	chmod 640 "$base/client-auth.db"

	cat > "$base/client-auth-verify.sh" <<'AUTH_EOF'
#!/bin/bash
set -eu
base="/etc/openvpn/server"
db="$base/client-auth.db"
cn="${common_name:-}"
case "$cn" in ''|*[!A-Za-z0-9_-]*) exit 1 ;; esac
[ -r "$db" ] && [ -r "$1" ] || exit 1
username=$(sed -n '1p' "$1")
password=$(sed -n '2p' "$1")
expected_user=$(awk -F '\t' -v cn="$cn" '$1 == cn { print $2; exit }' "$db")
expected_hash=$(awk -F '\t' -v cn="$cn" '$1 == cn { print $3; exit }' "$db")
if [ -z "$expected_user" ] && [ -z "$expected_hash" ] && [ -z "$username" ] && [ -z "$password" ]; then exit 0; fi
[ -n "$expected_user" ] && [ -n "$expected_hash" ] || exit 1
attempt_limit=5; lock_seconds=900
if [ -r "$base/auth-lockout-policy" ]; then read -r attempt_limit lock_seconds < "$base/auth-lockout-policy" || true; fi
[[ "$attempt_limit" =~ ^[1-9][0-9]*$ && "$attempt_limit" -le 20 ]] || attempt_limit=5
[[ "$lock_seconds" =~ ^[1-9][0-9]*$ && "$lock_seconds" -le 86400 ]] || lock_seconds=900
state="$base/auth-failures/$cn"
exec 9>"$state.lock"
flock -x 9
now=$(date +%s)
last=0; failures=0
if [ -r "$state" ]; then read -r last failures < "$state" || true; fi
[[ "$last" =~ ^[0-9]+$ ]] || last=0
[[ "$failures" =~ ^[0-9]+$ ]] || failures=0
if (( failures >= attempt_limit && now - last < lock_seconds )); then exit 1; fi
if (( now - last >= lock_seconds )); then failures=0; fi
salt=$(printf '%s' "$expected_hash" | cut -d '$' -f 3)
actual_hash=$(printf '%s' "$password" | openssl passwd -6 -salt "$salt" -stdin 2>/dev/null) || actual_hash=""
if [ "$username" = "$expected_user" ] && [ -n "$salt" ] && [ "$actual_hash" = "$expected_hash" ]; then
	rm -f "$state"
	session=$(printf '%s' "${proto:-unknown}_${untrusted_ip6:-${untrusted_ip:-unknown}}_${untrusted_port:-0}" | tr -c 'A-Za-z0-9_.-' '_')
	find "$base/auth-success" -maxdepth 1 -type f -name "$cn.*.auth" -mmin +10 -delete
	marker="$base/auth-success/$cn.$session.auth"
	tmp=$(mktemp "$base/auth-success/$cn.XXXXXX")
	printf 'ok\n' > "$tmp"
	chmod 640 "$tmp"
	mv -f "$tmp" "$marker"
	exit 0
fi
failures=$((failures + 1))
tmp=$(mktemp "$base/auth-failures/$cn.XXXXXX")
printf '%s %s\n' "$now" "$failures" > "$tmp"
mv -f "$tmp" "$state"
exit 1
AUTH_EOF
	cat > "$base/client-connect.sh" <<'CONNECT_EOF'
#!/bin/bash
set -eu
base="/etc/openvpn/server"
cn="${common_name:-}"
case "$cn" in ''|*[!A-Za-z0-9_-]*) exit 1 ;; esac
db="$base/client-auth.db"
if awk -F '\t' -v cn="$cn" '$1 == cn { found=1 } END { exit !found }' "$db"; then
	session=$(printf '%s' "${proto:-unknown}_${trusted_ip6:-${trusted_ip:-unknown}}_${trusted_port:-0}" | tr -c 'A-Za-z0-9_.-' '_')
	marker="$base/auth-success/$cn.$session.auth"
	[ -s "$marker" ] || exit 1
	rm -f "$marker"
fi
session=$(printf '%s' "${proto:-unknown}_${trusted_ip6:-${trusted_ip:-unknown}}_${trusted_port:-0}" | tr -c 'A-Za-z0-9_.-' '_')
state="$base/client-limit-state"
limits="$base/client-limits"
exec 9>"$state/lock"
flock -x 9
limit=1
if [ -r "$limits/$cn" ]; then
	limit=$(cat "$limits/$cn")
fi
[[ "$limit" =~ ^[1-9][0-9]*$ ]] || exit 1
marker="$state/$cn.$session.session"
find "$state" -maxdepth 1 -type f -name "$cn.*.session" -mmin +1440 -delete
count=$(find "$state" -maxdepth 1 -type f -name "$cn.*.session" | wc -l)
if [ ! -e "$marker" ] && [ "$count" -ge "$limit" ]; then
	exit 1
fi
: > "$marker"
CONNECT_EOF

	cat > "$base/client-disconnect.sh" <<'DISCONNECT_EOF'
#!/bin/bash
set -eu
cn="${common_name:-}"
case "$cn" in ''|*[!A-Za-z0-9_-]*) exit 0 ;; esac
session=$(printf '%s' "${proto:-unknown}_${trusted_ip6:-${trusted_ip:-unknown}}_${trusted_port:-0}" | tr -c 'A-Za-z0-9_.-' '_')
state="/etc/openvpn/server/client-limit-state"
exec 9>"$state/lock"
flock -x 9
rm -f "$state/$cn.$session.session"
DISCONNECT_EOF

	chown root:root "$base/client-auth-verify.sh" "$base/client-connect.sh" "$base/client-disconnect.sh"
	chmod 755 "$base/client-auth-verify.sh" "$base/client-connect.sh" "$base/client-disconnect.sh"
	if [ ! -e "$base/client-auth.db" ]; then
		install -o root -g "$group_name" -m 640 /dev/null "$base/client-auth.db"
	fi

	local conf
	for conf in "$OVPN_CONF" /etc/openvpn/server/server-tcp.conf; do
		[ -f "$conf" ] || continue
		grep -qxF 'duplicate-cn' "$conf" || echo 'duplicate-cn' >> "$conf"
		grep -qxF 'script-security 2' "$conf" || echo 'script-security 2' >> "$conf"
		grep -qxF 'auth-user-pass-optional' "$conf" || echo 'auth-user-pass-optional' >> "$conf"
		grep -qxF 'auth-user-pass-verify /etc/openvpn/server/client-auth-verify.sh via-file' "$conf" \
			|| echo 'auth-user-pass-verify /etc/openvpn/server/client-auth-verify.sh via-file' >> "$conf"
		grep -qxF 'client-connect /etc/openvpn/server/client-connect.sh' "$conf" \
			|| echo 'client-connect /etc/openvpn/server/client-connect.sh' >> "$conf"
		grep -qxF 'client-disconnect /etc/openvpn/server/client-disconnect.sh' "$conf" \
			|| echo 'client-disconnect /etc/openvpn/server/client-disconnect.sh' >> "$conf"
	done
	chown root:"$group_name" "$base/client-auth.db"
	chmod 640 "$base/client-auth.db"
}

change_openvpn_port() {
	local old_port old_protocol new_port remote_host conf_backup common_backup tcp_backup udp_common_backup tcp_common_backup requested_port="${1:-}"
	old_port=$(awk '$1 == "port" {print $2; exit}' "$OVPN_CONF")
	old_protocol=$(awk '$1 == "proto" {print $2; exit}' "$OVPN_CONF")
	[ "$old_protocol" != "tcp-server" ] || old_protocol=tcp
	[ ! -f /etc/openvpn/server/server-tcp.conf ] || old_protocol=both
	if [ "$old_protocol" = "both" ]; then
		ensure_dual_client_templates || return 1
		remote_host=$(awk '$1 == "remote" {print $2; exit}' /etc/openvpn/server/client-common-udp.txt)
	else
		remote_host=$(awk '$1 == "remote" {print $2; exit}' /etc/openvpn/server/client-common.txt)
	fi
	[ -n "$old_port" ] && [ -n "$old_protocol" ] && [ -n "$remote_host" ] || {
		echo "Could not read the current port/protocol/client endpoint."
		return 1
	}
	echo
	echo "Current OpenVPN port: $old_port/$old_protocol"
	if [ -n "$requested_port" ]; then
		new_port="$requested_port"
		[[ "$new_port" =~ ^[0-9]+$ && "$new_port" -ge 1 && "$new_port" -le 65535 ]] || { echo "Invalid port; enter a number from 1 to 65535."; return 1; }
	else
		read -rp "New port (1-65535, or b to cancel): " new_port
		[[ "$new_port" =~ ^[bB]$ || -z "$new_port" ]] && { echo "Port change cancelled. No changes were made."; return 0; }
		until [[ "$new_port" =~ ^[0-9]+$ && "$new_port" -ge 1 && "$new_port" -le 65535 ]]; do
			echo "Invalid port."
			read -rp "New port (1-65535, or b to cancel): " new_port
			[[ "$new_port" =~ ^[bB]$ || -z "$new_port" ]] && { echo "Port change cancelled. No changes were made."; return 0; }
		done
	fi
	[ "$new_port" != "$old_port" ] || { echo "The port is unchanged."; return 0; }
	port="$new_port"
	if ! port_is_available; then
		echo "The requested port is already in use; no changes were made."
		port="$old_port"
		return 1
	fi

	conf_backup=$(mktemp) || return 1
	common_backup=$(mktemp) || { rm -f "$conf_backup"; return 1; }
	tcp_backup=$(mktemp) || { rm -f "$conf_backup" "$common_backup"; return 1; }
	if [ "$old_protocol" = "both" ]; then
		udp_common_backup=$(mktemp) || { rm -f "$conf_backup" "$common_backup" "$tcp_backup"; return 1; }
		tcp_common_backup=$(mktemp) || { rm -f "$conf_backup" "$common_backup" "$tcp_backup" "$udp_common_backup"; return 1; }
	fi
	cp -p "$OVPN_CONF" "$conf_backup" || { rm -f "$conf_backup" "$common_backup" "$tcp_backup" "$udp_common_backup" "$tcp_common_backup"; return 1; }
	if [ "$old_protocol" = "both" ]; then
		cp -p /etc/openvpn/server/client-common-udp.txt "$udp_common_backup" || { rm -f "$conf_backup" "$common_backup" "$tcp_backup" "$udp_common_backup" "$tcp_common_backup"; return 1; }
		cp -p /etc/openvpn/server/client-common-tcp.txt "$tcp_common_backup" || { rm -f "$conf_backup" "$common_backup" "$tcp_backup" "$udp_common_backup" "$tcp_common_backup"; return 1; }
		cp -p /etc/openvpn/server/server-tcp.conf "$tcp_backup" || { rm -f "$conf_backup" "$common_backup" "$tcp_backup" "$udp_common_backup" "$tcp_common_backup"; return 1; }
	else
		cp -p /etc/openvpn/server/client-common.txt "$common_backup" || { rm -f "$conf_backup" "$common_backup" "$tcp_backup"; return 1; }
	fi

	if ! remove_firewall_rules; then
		rm -f "$conf_backup" "$common_backup" "$tcp_backup" "$udp_common_backup" "$tcp_common_backup"
		echo "Could not remove the old firewall rules; no port change was made."
		return 1
	fi
	sed -i "s/^port[[:space:]].*/port $new_port/" "$OVPN_CONF"
	if [ "$old_protocol" = "both" ]; then
		sed -i "s/^port[[:space:]].*/port $new_port/" /etc/openvpn/server/server-tcp.conf
		sed -i -E "s/(remote[[:space:]]+$remote_host[[:space:]]+)[0-9]+/\\1$new_port/g" /etc/openvpn/server/client-common-udp.txt /etc/openvpn/server/client-common-tcp.txt
	else
		sed -i "s/^remote[[:space:]].*/remote $remote_host $new_port/" /etc/openvpn/server/client-common.txt
	fi
	port="$new_port"
	protocol="$old_protocol"
	if grep -q '^server-ipv6 ' "$OVPN_CONF"; then ip6="enabled"; else ip6=""; fi

	if create_firewall_rules && update_selinux && restart_openvpn_service; then
		rm -f "$conf_backup" "$common_backup" "$tcp_backup" "$udp_common_backup" "$tcp_common_backup"
		echo "OpenVPN port changed to $new_port/$old_protocol."
		echo "Re-export existing client profiles so they use the new port."
		return 0
	fi

	echo "Port update failed; restoring the previous configuration."
	remove_firewall_rules || true
	cp -p "$conf_backup" "$OVPN_CONF"
	if [ "$old_protocol" = "both" ]; then
		cp -p "$udp_common_backup" /etc/openvpn/server/client-common-udp.txt
		cp -p "$tcp_common_backup" /etc/openvpn/server/client-common-tcp.txt
		cp -p "$tcp_backup" /etc/openvpn/server/server-tcp.conf
	else
		cp -p "$common_backup" /etc/openvpn/server/client-common.txt
	fi
	port="$old_port"
	protocol="$old_protocol"
	if grep -q '^server-ipv6 ' "$OVPN_CONF"; then ip6="enabled"; else ip6=""; fi
	create_firewall_rules || true
	update_selinux || true
	restart_openvpn_service || true
	rm -f "$conf_backup" "$common_backup" "$tcp_backup" "$udp_common_backup" "$tcp_common_backup"
	return 1
}

set_client_connection_limit() {
	check_clients || return 0
	select_client_to "set the simultaneous connection limit for" || { echo "Cancelled. No changes were made."; return 0; }
	local limit limit_file tmp backup had_old=0
	read -rp "Maximum simultaneous connections for $client (1-1000, or b to cancel): " limit
	[[ "$limit" =~ ^[bB]$ || -z "$limit" ]] && { echo "Cancelled. No changes were made."; return 0; }
	until [[ "$limit" =~ ^[0-9]+$ && "$limit" -ge 1 && "$limit" -le 1000 ]]; do
		echo "Enter an integer from 1 to 1000 or b to cancel."
		read -rp "Maximum simultaneous connections for $client: " limit
		[[ "$limit" =~ ^[bB]$ || -z "$limit" ]] && { echo "Cancelled. No changes were made."; return 0; }
	done
	ensure_client_control_scripts || return 1
	limit_file="/etc/openvpn/server/client-limits/$client"
	backup=$(mktemp) || return 1
	if [ -f "$limit_file" ]; then cp -p "$limit_file" "$backup" || { rm -f "$backup"; return 1; }; had_old=1; fi
	tmp=$(mktemp "$limit_file.XXXXXX") || { rm -f "$backup"; return 1; }
	printf '%s\n' "$limit" > "$tmp"
	chown root:"$group_name" "$tmp"; chmod 640 "$tmp"
	mv -f "$tmp" "$limit_file" || { rm -f "$tmp" "$backup"; return 1; }
	if restart_openvpn_service; then
		rm -f "$backup"
		echo "Connection limit for $client set to $limit."
	else
		if [ "$had_old" = 1 ]; then cp -p "$backup" "$limit_file"; else rm -f "$limit_file"; fi
		restart_openvpn_service || true
		rm -f "$backup"
		echo "Could not restart OpenVPN; the previous connection limit was restored."
		return 1
	fi
}
manage_client_authentication() {
	check_clients || return 0
	select_client_to "configure username/password for" || { echo "Cancelled. No changes were made."; return 0; }
	local db="/etc/openvpn/server/client-auth.db" tmp username password confirm salt hash action backup
	ensure_client_control_scripts || return 1
	backup=$(mktemp) || return 1
	cp -p "$db" "$backup" || { rm -f "$backup"; return 1; }

	if client_auth_enabled "$client"; then
		echo "$client currently has username/password authentication enabled."
		read -rp "Update credentials, disable authentication, keep current, or b to go back? [u/d/N/b]: " action
		case "$action" in
			b|B) rm -f "$backup"; echo "Cancelled. No changes were made."; return 0 ;;
			u|U) ;;
			d|D)
				tmp=$(mktemp "$db.XXXXXX") || { rm -f "$backup"; return 1; }
				awk -F '\t' -v cn="$client" '$1 != cn' "$db" > "$tmp"
				chown root:"$group_name" "$tmp"; chmod 640 "$tmp"; mv -f "$tmp" "$db"
				if restart_openvpn_service; then
					rm -f "$backup"
					echo "Username/password authentication disabled for $client."
					echo "Re-export the client profile to remove auth-user-pass."
					return 0
				fi
				cp -p "$backup" "$db"; restart_openvpn_service || true; rm -f "$backup"
				echo "Could not restart OpenVPN; previous credentials were restored."
				return 1
				;;
			*) rm -f "$backup"; echo "No changes made."; return 0 ;;
		esac
	else
		echo "Set a unique username and password for $client."
	fi

	read -rp "Username (or b to cancel): " username
	[[ "$username" =~ ^[bB]$ || -z "$username" ]] && { rm -f "$backup"; echo "Cancelled. No changes were made."; return 0; }
	until [[ "$username" =~ ^[A-Za-z0-9_.-]{1,64}$ ]]; do
		echo "Invalid username."
		read -rp "Username (or b to cancel): " username
		[[ "$username" =~ ^[bB]$ || -z "$username" ]] && { rm -f "$backup"; echo "Cancelled. No changes were made."; return 0; }
	done
	if awk -F '\t' -v user="$username" -v cn="$client" '$1 != cn && $2 == user { found=1 } END { exit !found }' "$db"; then
		rm -f "$backup"; echo "That username is already assigned to another client."; return 1
	fi
	read -rsp "Password (minimum ${password_min_length:-12} characters; b to cancel): " password; echo
	[[ "$password" =~ ^[bB]$ ]] && { unset password; rm -f "$backup"; echo "Cancelled. No changes were made."; return 0; }
	until [ "${#password}" -ge "${password_min_length:-12}" ]; do
		echo "Use at least ${password_min_length:-12} characters."
		read -rsp "Password (minimum ${password_min_length:-12} characters; b to cancel): " password; echo
		[[ "$password" =~ ^[bB]$ ]] && { unset password; rm -f "$backup"; echo "Cancelled. No changes were made."; return 0; }
	done
	read -rsp "Confirm password: " confirm; echo
	[[ "$confirm" =~ ^[bB]$ ]] && { unset password confirm; rm -f "$backup"; echo "Cancelled. No changes were made."; return 0; }
	until [ "$password" = "$confirm" ]; do
		echo "Passwords do not match."
		read -rsp "Password (minimum ${password_min_length:-12} characters): " password; echo
		[[ "$password" =~ ^[bB]$ ]] && { unset password confirm; rm -f "$backup"; echo "Cancelled. No changes were made."; return 0; }
		until [ "${#password}" -ge "${password_min_length:-12}" ]; do
			echo "Use at least ${password_min_length:-12} characters."
			read -rsp "Password (minimum ${password_min_length:-12} characters): " password; echo
			[[ "$password" =~ ^[bB]$ ]] && { unset password confirm; rm -f "$backup"; echo "Cancelled. No changes were made."; return 0; }
		done
		read -rsp "Confirm password: " confirm; echo
		[[ "$confirm" =~ ^[bB]$ ]] && { unset password confirm; rm -f "$backup"; echo "Cancelled. No changes were made."; return 0; }
	done

	salt=$(openssl rand -hex 8) || { unset password confirm; rm -f "$backup"; return 1; }
	hash=$(printf '%s' "$password" | openssl passwd -6 -salt "$salt" -stdin) || { unset password confirm; rm -f "$backup"; return 1; }
	unset password confirm
	tmp=$(mktemp "$db.XXXXXX") || { rm -f "$backup"; return 1; }
	awk -F '\t' -v cn="$client" '$1 != cn' "$db" > "$tmp"
	printf '%s\t%s\t%s\n' "$client" "$username" "$hash" >> "$tmp"
	chown root:"$group_name" "$tmp"; chmod 640 "$tmp"
	mv -f "$tmp" "$db" || { rm -f "$tmp" "$backup"; return 1; }
	if restart_openvpn_service; then
		rm -f "$backup"
		echo "Username/password authentication enabled or updated for $client."
		echo "Re-export the client profile; it will include auth-user-pass."
	else
		cp -p "$backup" "$db"; restart_openvpn_service || true; rm -f "$backup"
		echo "Could not restart OpenVPN; previous credentials were restored."
		return 1
	fi
}
restart_openvpn_service() {
	systemctl daemon-reload || return 1
	find /etc/openvpn/server/client-limit-state -maxdepth 1 -type f -name '*.session' -delete 2>/dev/null || true
	find /etc/openvpn/server/auth-success -maxdepth 1 -type f -delete 2>/dev/null || true
	if [ "$os" != "openSUSE" ]; then
		systemctl enable --now openvpn-server@server.service || return 1
		if [ -f /etc/openvpn/server/server-tcp.conf ]; then
			systemctl enable --now openvpn-server@server-tcp.service || {
				systemctl disable --now openvpn-server@server.service || true
				return 1
			}
		fi
	else
		systemctl enable --now openvpn@server.service || return 1
		if [ -f /etc/openvpn/server/server-tcp.conf ]; then
			systemctl enable --now openvpn@server-tcp.service || {
				systemctl disable --now openvpn@server.service || true
				return 1
			}
		fi
	fi
}

create_server_config() {
	local primary_protocol="$protocol"
	[ "$primary_protocol" = "both" ] && primary_protocol=udp
	[ "$primary_protocol" != "tcp" ] || primary_protocol=tcp-server
	cat > "$OVPN_CONF" <<EOF || exiterr "Could not write primary OpenVPN configuration."
local $ip
port $port
proto $primary_protocol
dev tun
ca ca.crt
cert server.crt
key server.key
dh dh.pem
auth SHA256
tls-crypt tc.key
topology subnet
server ${vpn_network} ${vpn_netmask}
EOF
	if [[ -z "$ip6" ]]; then
		echo 'push "block-ipv6"' >> "$OVPN_CONF" || exiterr "Could not write IPv6 client policy."
		echo 'push "ifconfig-ipv6 fddd:1194:1194:1194::2/64 fddd:1194:1194:1194::1"' >> "$OVPN_CONF" || exiterr "Could not write IPv6 tunnel settings."
	else
		echo 'server-ipv6 fddd:1194:1194:1194::/64' >> "$OVPN_CONF" || exiterr "Could not write IPv6 server network."
	fi
	if [ "$routing_mode" != "split" ]; then
		echo 'push "redirect-gateway def1 ipv6 bypass-dhcp"' >> "$OVPN_CONF" || exiterr "Could not write full-tunnel routing policy."
	fi
	echo 'ifconfig-pool-persist ipp.txt' >> "$OVPN_CONF" || exiterr "Could not configure client address persistence."
	create_dns_config || exiterr "Could not write client DNS settings."
	echo 'push "block-outside-dns"' >> "$OVPN_CONF" || exiterr "Could not write DNS leak protection policy."
	cat >> "$OVPN_CONF" <<EOF || exiterr "Could not write OpenVPN security settings."
keepalive 10 120
cipher AES-256-GCM
tls-version-min 1.2
tmp-dir /dev/shm
user nobody
group $group_name
persist-key
persist-tun
verb 3
crl-verify crl.pem
EOF
	if [ "$primary_protocol" = "udp" ]; then
		echo "explicit-exit-notify" >> "$OVPN_CONF" || exiterr "Could not configure UDP exit notification."
	fi
	ensure_client_control_scripts || exiterr "Could not install OpenVPN client control hooks."
	if [ "$protocol" = "both" ]; then
		cp "$OVPN_CONF" /etc/openvpn/server/server-tcp.conf || exiterr "Could not create TCP server configuration."
		sed -i \
			-e 's/^proto udp$/proto tcp-server/' \
			-e 's/^dev tun$/dev tun1/' \
			-e "s/^server ${vpn_network} ${vpn_netmask}$/server ${tcp_network} ${tcp_netmask}/" \
			-e 's/^ifconfig-pool-persist ipp\.txt$/ifconfig-pool-persist ipp-tcp.txt/' \
			-e '/^explicit-exit-notify$/d' \
			-e '/^push "ifconfig-ipv6 /d' \
			-e '/^server-ipv6 /d' \
			/etc/openvpn/server/server-tcp.conf || exiterr "Could not configure TCP server instance."
		[ -z "$ip6" ] || echo 'push "block-ipv6"' >> /etc/openvpn/server/server-tcp.conf || exiterr "Could not configure TCP IPv6 policy."
	fi
}
get_export_dir() {
	export_to_home_dir=0
	export_dir=~/
	if [ -n "$SUDO_USER" ] && getent group "$SUDO_USER" >/dev/null 2>&1; then
		user_home_dir=$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6)
		if [ -d "$user_home_dir" ] && [ "$user_home_dir" != "/" ]; then
			export_dir="$user_home_dir/"
			export_to_home_dir=1
		fi
	fi
}

write_client_profile() {
	local profile="$1" common_file="$2" tmp
	[ -s "$common_file" ] || { echo "Missing client connection template: $common_file" >&2; return 1; }
	[ -s /etc/openvpn/server/easy-rsa/pki/ca.crt ] || return 1
	[ -s /etc/openvpn/server/easy-rsa/pki/issued/"$client".crt ] || return 1
	[ -s /etc/openvpn/server/easy-rsa/pki/private/"$client".key ] || return 1
	[ -s /etc/openvpn/server/tc.key ] || return 1
	tmp=$(mktemp "$profile.XXXXXX") || return 1
	{
		cat "$common_file"
		if client_auth_enabled "$client"; then echo "auth-user-pass"; fi
		echo "<ca>"
		cat /etc/openvpn/server/easy-rsa/pki/ca.crt
		echo "</ca>"
		echo "<cert>"
		sed -ne '/BEGIN CERTIFICATE/,$ p' /etc/openvpn/server/easy-rsa/pki/issued/"$client".crt
		echo "</cert>"
		echo "<key>"
		cat /etc/openvpn/server/easy-rsa/pki/private/"$client".key
		echo "</key>"
		echo "<tls-crypt>"
		sed -ne '/BEGIN OpenVPN Static key/,$ p' /etc/openvpn/server/tc.key
		echo "</tls-crypt>"
	} > "$tmp" || { rm -f "$tmp"; return 1; }
	chmod 600 "$tmp" || { rm -f "$tmp"; return 1; }
	if [ "$export_to_home_dir" = 1 ]; then chown "$SUDO_USER:$SUDO_USER" "$tmp" || { rm -f "$tmp"; return 1; }; fi
	mv -f "$tmp" "$profile" || { rm -f "$tmp"; return 1; }
}
ensure_dual_client_templates() {
	local host port proto proto_name source_file target_file udp_tmp tcp_tmp
	local base="/etc/openvpn/server"
	[ -f "$base/server-tcp.conf" ] || return 0
	if [ -s "$base/client-common-udp.txt" ] && [ -s "$base/client-common-tcp.txt" ]; then return 0; fi
	for source_file in "$base/client-common-udp.txt" "$base/client-common-tcp.txt" "$base/client-common.txt"; do
		[ -s "$source_file" ] || continue
		host=$(awk '$1 == "remote" {print $2; exit}' "$source_file")
		port=$(awk '$1 == "remote" {print $3; exit}' "$source_file")
		[ -n "$host" ] && [[ "$port" =~ ^[0-9]+$ ]] && break
		host=""; port=""
	done
	[ -n "$host" ] && [[ "$port" =~ ^[0-9]+$ ]] || { echo "Cannot reconstruct UDP/TCP client endpoints; no valid existing remote endpoint was found."; return 1; }
	udp_tmp=$(mktemp "$base/client-common-udp.txt.XXXXXX") || return 1
	tcp_tmp=$(mktemp "$base/client-common-tcp.txt.XXXXXX") || { rm -f "$udp_tmp"; return 1; }
	for proto in udp tcp; do
		proto_name="$proto"; [ "$proto" != tcp ] || proto_name=tcp-client
		if [ "$proto" = udp ]; then target_file="$udp_tmp"; else target_file="$tcp_tmp"; fi
		cat > "$target_file" <<EOF
client
dev tun
proto $proto_name
remote $host $port
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server
auth SHA256
cipher AES-256-GCM
ignore-unknown-option block-outside-dns block-ipv6
auth-nocache
tls-version-min 1.2
verb 3
EOF
	done
	chmod 644 "$udp_tmp" "$tcp_tmp" || { rm -f "$udp_tmp" "$tcp_tmp"; return 1; }
	mv -f "$udp_tmp" "$base/client-common-udp.txt" || { rm -f "$udp_tmp" "$tcp_tmp"; return 1; }
	mv -f "$tcp_tmp" "$base/client-common-tcp.txt" || { rm -f "$udp_tmp"; return 1; }
}

new_client() {
	get_export_dir
	if [ -f /etc/openvpn/server/server-tcp.conf ]; then
		ensure_dual_client_templates || return 1
		if write_client_profile "$export_dir$client-udp.ovpn" /etc/openvpn/server/client-common-udp.txt \
			&& write_client_profile "$export_dir$client-tcp.ovpn" /etc/openvpn/server/client-common-tcp.txt; then
			return 0
		fi
		rm -f "$export_dir$client-udp.ovpn" "$export_dir$client-tcp.ovpn"
		return 1
	else
		write_client_profile "$export_dir$client.ovpn" /etc/openvpn/server/client-common.txt
	fi
}

update_sysctl() {
	mkdir -p /etc/sysctl.d
	local state_dir="/etc/openvpn/server"
	# Preserve existing forwarding and TCP tuning; other VPNs/GRE/backhaul may depend on them.
	if [ ! -f "$state_dir/previous-ip-forward" ] && [ -r /proc/sys/net/ipv4/ip_forward ]; then
		cat /proc/sys/net/ipv4/ip_forward > "$state_dir/previous-ip-forward"
	fi
	if [ ! -f "$state_dir/previous-ipv6-forward" ] && [ -r /proc/sys/net/ipv6/conf/all/forwarding ]; then
		cat /proc/sys/net/ipv6/conf/all/forwarding > "$state_dir/previous-ipv6-forward"
	fi
	if [ ! -f "$state_dir/previous-tcp-tuning" ]; then
		printf '%s\n%s\n' "$(sysctl -n net.core.default_qdisc 2>/dev/null || echo fq_codel)" "$(cat /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null || echo cubic)" > "$state_dir/previous-tcp-tuning"
	fi
	conf_fwd="/etc/sysctl.d/99-openvpn-forward.conf"
	conf_opt="/etc/sysctl.d/99-openvpn-optimize.conf"
	local target backup marker
	for target in "$conf_fwd" "$conf_opt"; do
		case "$target" in
			"$conf_fwd") backup="$state_dir/previous-forward-config"; marker="$state_dir/previous-forward-config-state" ;;
			*) backup="$state_dir/previous-optimize-config"; marker="$state_dir/previous-optimize-config-state" ;;
		esac
		if [ ! -f "$marker" ]; then
			if [ -e "$target" ] || [ -L "$target" ]; then
				cp -p "$target" "$backup" || return 1
				printf 'present\n' > "$marker"
			else
				printf 'absent\n' > "$marker"
			fi
		fi
	done
	echo 'net.ipv4.ip_forward=1' > "$conf_fwd"
	if [[ -n "$ip6" ]]; then echo "net.ipv6.conf.all.forwarding=1" >> "$conf_fwd"; fi
	: > "$conf_opt"
	if modprobe -q tcp_bbr \
		&& printf '%s\n%s' "4.20" "$(uname -r)" | sort -C -V \
		&& [ -f /proc/sys/net/ipv4/tcp_congestion_control ]; then
cat >> "$conf_opt" <<'EOF'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
EOF
	fi
	sysctl -e -q -p "$conf_fwd" || return 1
	sysctl -e -q -p "$conf_opt" || return 1
}
update_rclocal() {
	# firewalld persists its own rules; rc.local is only needed for the iptables unit.
	[ -f /etc/systemd/system/openvpn-iptables.service ] || return 0
	local state_dir="/etc/openvpn/server" backup="$state_dir/previous-rc-local" marker="$state_dir/previous-rc-local-state"
	if [ ! -f "$marker" ]; then
		if [ -e /etc/rc.local ] || [ -L /etc/rc.local ]; then
			cp -p /etc/rc.local "$backup" || return 1
			printf 'present\n' > "$marker"
		else
			printf 'absent\n' > "$marker"
		fi
	fi
	ipt_cmd="systemctl restart openvpn-iptables.service"
	if ! grep -qs "$ipt_cmd" /etc/rc.local; then
		if [ ! -f /etc/rc.local ]; then
			echo '#!/bin/sh' > /etc/rc.local
		else
			if [ "$os" = "ubuntu" ] || [ "$os" = "debian" ]; then
				sed --follow-symlinks -i '/^exit 0/d' /etc/rc.local
			fi
		fi
cat >> /etc/rc.local <<EOF

$ipt_cmd
EOF
		if [ "$os" = "ubuntu" ] || [ "$os" = "debian" ]; then
			echo "exit 0" >> /etc/rc.local
		fi
		chmod +x /etc/rc.local
	fi
}

update_selinux() {
	# If SELinux is enabled and a custom port was selected, we need this
	if sestatus 2>/dev/null | grep "Current mode" | grep -q "enforcing" && [[ "$port" != 1194 ]]; then
		# Install semanage if not already present
		if ! hash semanage 2>/dev/null; then
			if [[ "$os_version" -eq 7 ]]; then
				# Centos 7
				(
					set -x
					yum -y -q install policycoreutils-python >/dev/null
				) || exiterr3
			else
				# CentOS 8/9/10, RHEL, Fedora or Amazon Linux 2023
				(
					set -x
					dnf install -y policycoreutils-python-utils >/dev/null
				) || exiterr5
			fi
		fi
		if [ "$protocol" = "both" ]; then
			semanage port -a -t openvpn_port_t -p udp "$port" 2>/dev/null || semanage port -m -t openvpn_port_t -p udp "$port"
			semanage port -a -t openvpn_port_t -p tcp "$port" 2>/dev/null || semanage port -m -t openvpn_port_t -p tcp "$port"
		else
			semanage port -a -t openvpn_port_t -p "$protocol" "$port"
		fi
	fi
}

create_client_common() {
	[[ -n "$public_ip" ]] && ip="$public_ip"
	if [ "$protocol" = "both" ]; then
		cat > /etc/openvpn/server/client-common-udp.txt <<EOF || return 1
client
dev tun
proto udp
remote $ip $port
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server
auth SHA256
cipher AES-256-GCM
ignore-unknown-option block-outside-dns block-ipv6
auth-nocache
tls-version-min 1.2
verb 3
EOF
		cat > /etc/openvpn/server/client-common-tcp.txt <<EOF || return 1
client
dev tun
proto tcp-client
remote $ip $port
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server
auth SHA256
cipher AES-256-GCM
ignore-unknown-option block-outside-dns block-ipv6
auth-nocache
tls-version-min 1.2
verb 3
EOF
	else
		local client_protocol="$protocol"
		[ "$client_protocol" != "tcp" ] || client_protocol=tcp-client
		cat > /etc/openvpn/server/client-common.txt <<EOF || return 1
client
dev tun
proto $client_protocol
remote $ip $port
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server
auth SHA256
cipher AES-256-GCM
ignore-unknown-option block-outside-dns block-ipv6
auth-nocache
tls-version-min 1.2
verb 3
EOF
	fi
}
start_openvpn_service() {
	if [ "$os" = "openSUSE" ]; then
		ln -s /etc/openvpn/server/* /etc/openvpn >/dev/null 2>&1
	fi
	if [ "$os" != "openSUSE" ]; then
		systemctl enable --now openvpn-server@server.service || return 1
		[ ! -f /etc/openvpn/server/server-tcp.conf ] || systemctl enable --now openvpn-server@server-tcp.service || return 1
	else
		systemctl enable --now openvpn@server.service || return 1
		[ ! -f /etc/openvpn/server/server-tcp.conf ] || systemctl enable --now openvpn@server-tcp.service || return 1
	fi
}

install_mcp_manager() {
	echo
	echo "Optional AI control for OpenVPN is provided by the local MCP service."
	echo "It runs on this VPS and exposes authenticated HTTPS Streamable HTTP at its public IP; no domain or vendor-specific tunnel is required."
	if systemctl is-active --quiet openvpn-manager-mcp.service 2>/dev/null; then
		echo "An MCP HTTPS service is already installed. This can update it."
	fi
	read -rp "Install or update the optional OpenVPN MCP service now? [y/N]: " mcp_answer
	case "$mcp_answer" in [yY]|[yY][eE][sS]) ;; *) echo "MCP installation skipped."; return 0 ;; esac
	local mcp_installer
	mcp_installer=$(mktemp /tmp/openvpn-mcp-install.XXXXXX) || return 1
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL "https://raw.githubusercontent.com/meisamvalas/openvpn-install/feature/personal-openvpn-manager/mcp-server/install.sh" -o "$mcp_installer" || {
			rm -f "$mcp_installer"; echo "Could not download MCP installer."; return 1;
		}
	else
		wget -qO "$mcp_installer" "https://raw.githubusercontent.com/meisamvalas/openvpn-install/feature/personal-openvpn-manager/mcp-server/install.sh" || {
			rm -f "$mcp_installer"; echo "Could not download MCP installer."; return 1;
		}
	fi
	bash "$mcp_installer"
	local mcp_status=$?
	rm -f "$mcp_installer"
	return "$mcp_status"
}

finish_setup() {
	echo
	echo "Finished!"
	print_client_action created
	echo "New clients can be added from Client Management."
	install_mcp_manager || echo "Warning: optional MCP installation did not complete. Run the MCP option from the manager menu to retry."
}

terminal_clear() {
	if [ -t 1 ] && [ "${TERM:-dumb}" != "dumb" ]; then printf '\033[H\033[2J'; else printf '\n'; fi
}

tui_server_summary() {
	local server_ip os_name cpu_count ram_total vpn_status
	server_ip=$(hostname -I 2>/dev/null | awk '{print $1}'); [ -n "$server_ip" ] || server_ip="Unknown"
	os_name=$(. /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-Linux}")
	cpu_count=$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf '?')
	ram_total=$(awk '/MemTotal/ {printf "%.1f GB", $2/1024/1024}' /proc/meminfo 2>/dev/null)
	if [ -e "$OVPN_CONF" ]; then
		if systemctl is-active --quiet openvpn-server@server.service 2>/dev/null || systemctl is-active --quiet openvpn@server.service 2>/dev/null; then vpn_status="Installed / Running"; else vpn_status="Installed / Stopped"; fi
	else vpn_status="Not installed"; fi
	printf '  Server IP   : %-34s\n' "$server_ip"
	printf '  OS          : %-34.34s\n' "$os_name"
	printf '  CPU / RAM   : %-34s\n' "$cpu_count cores / ${ram_total:-Unknown}"
	printf '  OpenVPN     : %-34s\n' "$vpn_status"
}

# Arrow-key selector. MENU_SELECTION is the zero-based selected item.
# Return 0 means Enter; return 1 means Esc.
tui_select() {
	local title="$1" hint="${2:-↑/↓ Move   Enter Select   Esc Back}"
	shift 2
	local -a items=("$@")
	local selected=0 key key2 key3 i use_color=0
	[ "${#items[@]}" -gt 0 ] || return 1
	if [ -t 1 ] && [ "${TERM:-dumb}" != "dumb" ] && [ -z "${NO_COLOR:-}" ]; then use_color=1; fi
	if [ ! -t 0 ] || [ ! -t 1 ]; then
		printf '%s\n' "$title"
		for ((i=0; i<${#items[@]}; i++)); do printf '  %d) %s\n' "$((i+1))" "${items[$i]}"; done
		printf 'Select a number (or 0 to cancel): '
		IFS= read -r selected || return 1
		[[ "$selected" =~ ^[0-9]+$ ]] || return 1
		[ "$selected" -ge 1 ] && [ "$selected" -le "${#items[@]}" ] || return 1
		MENU_SELECTION=$((selected - 1))
		return 0
	fi
	while true; do
		terminal_clear
		[ "$use_color" = 1 ] && printf '\033[1;36m'
		printf '╔══════════════════════════════════════════════════════╗\n'
		printf '║             OPENVPN PERSONAL MANAGER                ║\n'
		printf '╠══════════════════════════════════════════════════════╣\n'
		[ "$use_color" = 1 ] && printf '\033[0m'
		tui_server_summary
		printf '╠══════════════════════════════════════════════════════╣\n'
		printf '║  %-52.52s║\n' "$title"
		printf '╟──────────────────────────────────────────────────────╢\n'
		for ((i=0; i<${#items[@]}; i++)); do
			if [ "$i" -eq "$selected" ]; then
				if [ "$use_color" = 1 ]; then printf '\033[1;32m║  ❯ %-49.49s║\033[0m\n' "${items[$i]}"; else printf '║  > %-49.49s║\n' "${items[$i]}"; fi
			else
				printf '║      %-46.46s║\n' "${items[$i]}"
			fi
		done
		printf '╠══════════════════════════════════════════════════════╣\n'
		printf '║  %-52.52s║\n' "$hint"
		printf '╚══════════════════════════════════════════════════════╝\n'
		IFS= read -rsn1 key || return 1
		case "$key" in
			$'\x1b')
				key2=""
				if IFS= read -rsn1 -t 0.12 key2 2>/dev/null; then
					if [ "$key2" = "[" ]; then
						key3=""; IFS= read -rsn1 -t 0.12 key3 2>/dev/null || true
						case "$key3" in A) ((selected > 0)) && ((selected--)) ;; B) ((selected < ${#items[@]} - 1)) && ((selected++)) ;; esac
					fi
				else return 1; fi
				;;
			"") MENU_SELECTION=$selected; return 0 ;;
			$'\n'|$'\r') MENU_SELECTION=$selected; return 0 ;;
			"k"|"K") ((selected > 0)) && ((selected--)) ;;
			"j"|"J") ((selected < ${#items[@]} - 1)) && ((selected++)) ;;
		esac
	done
}
select_initial_menu_option() {
	local -a items=("Install OpenVPN" "Exit")
	tui_select "MAIN MENU" "↑/↓ Navigate   Enter Select   Esc Exit" "${items[@]}" || return 1
	[ "$MENU_SELECTION" -eq 0 ]
}

change_routing_mode() {
	local -a choices=("Full tunnel (route all client internet traffic through VPN)" "Split tunnel (only route VPN network traffic)" "Back")
	local desired old_mode backup tcp_backup conf
	tui_select "SERVER SETTINGS / ROUTING" "↑/↓ Navigate   Enter Select   Esc Back" "${choices[@]}" || return 0
	case "$MENU_SELECTION" in 0) desired=full ;; 1) desired=split ;; *) return 0 ;; esac
	[ "$desired" != "$routing_mode" ] || { echo "Routing mode is unchanged."; return 0; }
	old_mode="$routing_mode"
	backup=$(mktemp) || return 1
	cp -p "$OVPN_CONF" "$backup" || { rm -f "$backup"; return 1; }
	if [ -f /etc/openvpn/server/server-tcp.conf ]; then
		tcp_backup=$(mktemp) || { rm -f "$backup"; return 1; }
		cp -p /etc/openvpn/server/server-tcp.conf "$tcp_backup" || { rm -f "$backup" "$tcp_backup"; return 1; }
	fi
	for conf in "$OVPN_CONF" /etc/openvpn/server/server-tcp.conf; do
		[ -f "$conf" ] || continue
		if [ "$desired" = full ]; then
			grep -q '^push "redirect-gateway ' "$conf" || echo 'push "redirect-gateway def1 ipv6 bypass-dhcp"' >> "$conf"
		else
			sed -i '/^push "redirect-gateway /d' "$conf"
		fi
	done
	if restart_openvpn_service; then
		routing_mode="$desired"
		rm -f "$backup" "$tcp_backup"
		echo "Routing mode changed to $routing_mode tunnel."
	else
		cp -p "$backup" "$OVPN_CONF"
		[ ! -f /etc/openvpn/server/server-tcp.conf ] || cp -p "$tcp_backup" /etc/openvpn/server/server-tcp.conf
		routing_mode="$old_mode"
		restart_openvpn_service || true
		rm -f "$backup" "$tcp_backup"
		echo "Could not restart OpenVPN; the previous routing configuration was restored."
		return 1
	fi
}
change_dns_settings() {
	local original_conf="$OVPN_CONF" conf udp_backup tcp_backup=""
	udp_backup=$(mktemp) || return 1
	cp -p "$OVPN_CONF" "$udp_backup" || { rm -f "$udp_backup"; return 1; }
	if [ -f /etc/openvpn/server/server-tcp.conf ]; then
		tcp_backup=$(mktemp) || { rm -f "$udp_backup"; return 1; }
		cp -p /etc/openvpn/server/server-tcp.conf "$tcp_backup" || { rm -f "$udp_backup" "$tcp_backup"; return 1; }
	fi
	select_dns
	for conf in "$OVPN_CONF" /etc/openvpn/server/server-tcp.conf; do
		[ -f "$conf" ] || continue
		sed -i '/^push "dhcp-option DNS /d' "$conf"
		OVPN_CONF="$conf"
		if ! create_dns_config; then
			cp -p "$udp_backup" "$original_conf"
			[ ! -f /etc/openvpn/server/server-tcp.conf ] || cp -p "$tcp_backup" /etc/openvpn/server/server-tcp.conf
			OVPN_CONF="$original_conf"; rm -f "$udp_backup" "$tcp_backup"
			echo "Could not write DNS settings; previous settings were restored."
			return 1
		fi
	done
	OVPN_CONF="$original_conf"
	if restart_openvpn_service; then
		rm -f "$udp_backup" "$tcp_backup"
		echo "Client DNS settings updated."
	else
		cp -p "$udp_backup" "$original_conf"
		[ ! -f /etc/openvpn/server/server-tcp.conf ] || cp -p "$tcp_backup" /etc/openvpn/server/server-tcp.conf
		restart_openvpn_service || true
		rm -f "$udp_backup" "$tcp_backup"
		echo "Could not restart OpenVPN; the previous DNS settings were restored."
		return 1
	fi
}
show_server_configuration() {
	local dns_lines cert_lifetime lock_attempts lock_seconds min_password
	echo
	echo "OpenVPN server configuration"
	echo "  Protocol      : $protocol"
	echo "  Port          : $port"
	echo "  Primary subnet: $vpn_cidr"
	[ -z "$tcp_cidr" ] || echo "  TCP subnet    : $tcp_cidr"
	echo "  Routing       : $routing_mode tunnel"
	dns_lines=$(awk -F 'DNS |"' '/^push "dhcp-option DNS / {print $2}' "$OVPN_CONF" | paste -sd ',' -)
	[ -n "$dns_lines" ] || dns_lines="Not configured"
	echo "  Client DNS    : $dns_lines"
	cert_lifetime=$(cat /etc/openvpn/server/cert-validity-days 2>/dev/null || echo "Unknown")
	echo "  Cert lifetime : $cert_lifetime days"
	read -r lock_attempts lock_seconds < /etc/openvpn/server/auth-lockout-policy 2>/dev/null || { lock_attempts=5; lock_seconds=900; }
	read -r min_password < /etc/openvpn/server/auth-password-min-length 2>/dev/null || min_password=12
	echo "  Auth policy   : min $min_password chars; $lock_attempts failures / $((lock_seconds / 60)) min lockout"
	echo "  Security      : AES-256-GCM, TLS 1.2+, tls-crypt"
	echo "  UDP service   : $(systemctl is-active openvpn-server@server.service 2>/dev/null || systemctl is-active openvpn@server.service 2>/dev/null || true)"
	if [ -f /etc/openvpn/server/server-tcp.conf ]; then
		echo "  TCP service   : $(systemctl is-active openvpn-server@server-tcp.service 2>/dev/null || systemctl is-active openvpn@server-tcp.service 2>/dev/null || true)"
	fi
}
manage_auth_lockout_policy() {
	ensure_client_control_scripts || return 1
	local attempts seconds minutes min_length tmp_policy tmp_length backup_policy backup_length old_attempts old_seconds old_min_length
	attempts=5; seconds=900; min_length=12
	if [ -r /etc/openvpn/server/auth-lockout-policy ]; then read -r attempts seconds < /etc/openvpn/server/auth-lockout-policy || true; fi
	if [ -r /etc/openvpn/server/auth-password-min-length ]; then read -r min_length < /etc/openvpn/server/auth-password-min-length || true; fi
	[[ "$attempts" =~ ^[1-9][0-9]*$ && "$attempts" -le 20 ]] || attempts=5
	[[ "$seconds" =~ ^[1-9][0-9]*$ && "$seconds" -le 86400 ]] || seconds=900
	[[ "$min_length" =~ ^[0-9]+$ && "$min_length" -ge 12 && "$min_length" -le 64 ]] || min_length=12
	minutes=$(( (seconds + 59) / 60 ))
	old_attempts="$attempts"; old_seconds="$seconds"; old_min_length="$min_length"
	backup_policy=$(mktemp) || return 1
	backup_length=$(mktemp) || { rm -f "$backup_policy"; return 1; }
	cp -p /etc/openvpn/server/auth-lockout-policy "$backup_policy" || { rm -f "$backup_policy" "$backup_length"; return 1; }
	cp -p /etc/openvpn/server/auth-password-min-length "$backup_length" || { rm -f "$backup_policy" "$backup_length"; return 1; }
	echo
	echo "Authentication security policy."
	echo "Current policy: minimum password $min_length characters; $attempts failed attempts; $minutes-minute lockout."
	read -rp "Minimum password length [${min_length}] (12-64, b to cancel): " new_min_length
	[[ "$new_min_length" =~ ^[bB]$ ]] && { rm -f "$backup_policy" "$backup_length"; echo "Cancelled."; return 0; }
	[ -n "$new_min_length" ] || new_min_length="$min_length"
	until [[ "$new_min_length" =~ ^[0-9]+$ && "$new_min_length" -ge 12 && "$new_min_length" -le 64 ]]; do
		echo "Enter a number from 12 to 64."
		read -rp "Minimum password length [${min_length}]: " new_min_length
		[[ "$new_min_length" =~ ^[bB]$ ]] && { rm -f "$backup_policy" "$backup_length"; echo "Cancelled."; return 0; }
		[ -n "$new_min_length" ] || new_min_length="$min_length"
	done
	read -rp "Maximum failed attempts [${attempts}] (1-20, b to cancel): " new_attempts
	[[ "$new_attempts" =~ ^[bB]$ ]] && { rm -f "$backup_policy" "$backup_length"; echo "Cancelled."; return 0; }
	[ -n "$new_attempts" ] || new_attempts="$attempts"
	until [[ "$new_attempts" =~ ^[0-9]+$ && "$new_attempts" -ge 1 && "$new_attempts" -le 20 ]]; do
		echo "Enter a number from 1 to 20."
		read -rp "Maximum failed attempts [${attempts}]: " new_attempts
		[[ "$new_attempts" =~ ^[bB]$ ]] && { rm -f "$backup_policy" "$backup_length"; echo "Cancelled."; return 0; }
		[ -n "$new_attempts" ] || new_attempts="$attempts"
	done
	read -rp "Lockout duration in minutes [${minutes}] (1-1440, b to cancel): " new_minutes
	[[ "$new_minutes" =~ ^[bB]$ ]] && { rm -f "$backup_policy" "$backup_length"; echo "Cancelled."; return 0; }
	[ -n "$new_minutes" ] || new_minutes="$minutes"
	until [[ "$new_minutes" =~ ^[0-9]+$ && "$new_minutes" -ge 1 && "$new_minutes" -le 1440 ]]; do
		echo "Enter a number from 1 to 1440."
		read -rp "Lockout duration in minutes [${minutes}]: " new_minutes
		[[ "$new_minutes" =~ ^[bB]$ ]] && { rm -f "$backup_policy" "$backup_length"; echo "Cancelled."; return 0; }
		[ -n "$new_minutes" ] || new_minutes="$minutes"
	done
	tmp_policy=$(mktemp /etc/openvpn/server/auth-lockout-policy.XXXXXX) || { rm -f "$backup_policy" "$backup_length"; return 1; }
	tmp_length=$(mktemp /etc/openvpn/server/auth-password-min-length.XXXXXX) || { rm -f "$tmp_policy" "$backup_policy" "$backup_length"; return 1; }
	printf '%s %s\n' "$new_attempts" "$((new_minutes * 60))" > "$tmp_policy"
	printf '%s\n' "$new_min_length" > "$tmp_length"
	chown root:"$group_name" "$tmp_policy" "$tmp_length"; chmod 640 "$tmp_policy" "$tmp_length"
	mv -f "$tmp_policy" /etc/openvpn/server/auth-lockout-policy || { rm -f "$tmp_policy" "$tmp_length" "$backup_policy" "$backup_length"; return 1; }
	if ! mv -f "$tmp_length" /etc/openvpn/server/auth-password-min-length; then
		cp -p "$backup_policy" /etc/openvpn/server/auth-lockout-policy
		rm -f "$tmp_length" "$backup_policy" "$backup_length"
		return 1
	fi
	auth_attempt_limit="$new_attempts"; auth_lockout_seconds=$((new_minutes * 60)); password_min_length="$new_min_length"
	if restart_openvpn_service; then
		rm -f "$backup_policy" "$backup_length"
		echo "Authentication policy updated. New password minimum applies to future credential changes."
	else
		cp -p "$backup_policy" /etc/openvpn/server/auth-lockout-policy
		cp -p "$backup_length" /etc/openvpn/server/auth-password-min-length
		auth_attempt_limit="$old_attempts"; auth_lockout_seconds="$old_seconds"; password_min_length="$old_min_length"
		restart_openvpn_service || true
		rm -f "$backup_policy" "$backup_length"
		echo "Could not restart OpenVPN; the previous authentication policy was restored."
		return 1
	fi
}
select_menu_option() {
	local -a main_items=("Client Management" "Server Settings" "Authentication Settings" "Install/Update AI MCP" "Uninstall OpenVPN" "Exit")
	local -a client_items=("Add a new client" "Export client configuration" "List existing clients" "Revoke a client" "Set per-client simultaneous connection limit" "Back")
	local -a server_items=("Change OpenVPN port" "Change routing mode" "Change client DNS" "View server configuration" "Back")
	local -a auth_items=("Manage per-client username/password" "Configure failed-login lockout" "Back")
	if ! tui_select "MAIN MENU" "↑/↓ Navigate   Enter Select   Esc Exit" "${main_items[@]}"; then option=9; return; fi
	case "$MENU_SELECTION" in
		0)
			if tui_select "CLIENT MANAGEMENT" "↑/↓ Navigate   Enter Select   Esc Back" "${client_items[@]}"; then
				case "$MENU_SELECTION" in 0) option=1 ;; 1) option=2 ;; 2) option=3 ;; 3) option=4 ;; 4) option=5 ;; *) option=0 ;; esac
			else option=0; fi
			;;
		1)
			if tui_select "SERVER SETTINGS" "↑/↓ Navigate   Enter Select   Esc Back" "${server_items[@]}"; then
				case "$MENU_SELECTION" in 0) option=7 ;; 1) option=10 ;; 2) option=13 ;; 3) option=11 ;; *) option=0 ;; esac
			else option=0; fi
			;;
		2)
			if tui_select "AUTHENTICATION SETTINGS" "↑/↓ Navigate   Enter Select   Esc Back" "${auth_items[@]}"; then
				case "$MENU_SELECTION" in 0) option=6 ;; 1) option=12 ;; *) option=0 ;; esac
			else option=0; fi
			;;
		3) option=14 ;;
		4) option=8 ;;
		5) option=9 ;;
	esac
}
show_clients() {
	tail -n +2 /etc/openvpn/server/easy-rsa/pki/index.txt | grep "^V" | cut -d '=' -f 2 | nl -s ') '
}

enter_client_name() {
	echo
	echo "Provide a name for the client:"
	read -rp "Name (or b to go back): " unsanitized_client
	[[ "$unsanitized_client" =~ ^[bB]$ || -z "$unsanitized_client" ]] && { echo "Cancelled. No changes were made."; return 1; }
	set_client_name
	while [[ -z "$client" || -e /etc/openvpn/server/easy-rsa/pki/issued/"$client".crt ]]; do
		if [ -z "$client" ]; then
			echo "Invalid client name. Use one word only, no special characters except '-' and '_'."
		else
			echo "$client: invalid name. Client already exists."
		fi
		read -rp "Name (or b to go back): " unsanitized_client
		[[ "$unsanitized_client" =~ ^[bB]$ || -z "$unsanitized_client" ]] && { echo "Cancelled. No changes were made."; return 1; }
		set_client_name
	done
}

build_client_config() {
	cd /etc/openvpn/server/easy-rsa/ || exit 1
	(
		set -x
		./easyrsa --batch --days="${cert_days:-825}" build-client-full "$client" nopass >/dev/null 2>&1
	)
}

print_client_action() {
	echo
	if [ -f /etc/openvpn/server/server-tcp.conf ]; then
		echo "$client $1. UDP profile: $export_dir$client-udp.ovpn"
		echo "$client $1. TCP profile: $export_dir$client-tcp.ovpn"
	else
		echo "$client $1. Configuration available in: $export_dir$client.ovpn"
	fi
}

print_check_clients() {
	echo
	echo "Checking for existing client(s)..."
}

check_clients() {
	num_of_clients=$(tail -n +2 /etc/openvpn/server/easy-rsa/pki/index.txt | grep -c "^V")
	if [[ "$num_of_clients" = 0 ]]; then
		echo
		echo "There are no existing clients!"
		return 1
	fi
}

print_client_total() {
	if [ "$num_of_clients" = 1 ]; then
		printf '\n%s\n' "Total: 1 client"
	elif [ -n "$num_of_clients" ]; then
		printf '\n%s\n' "Total: $num_of_clients clients"
	fi
}

select_client_to() {
	echo
	echo "Select the client to $1:"
	show_clients
	read -rp "Client (number or b to go back): " client_num
	[[ "$client_num" =~ ^[bB]$ ]] && return 1
	until [[ "$client_num" =~ ^[0-9]+$ && "$client_num" -ge 1 && "$client_num" -le "$num_of_clients" ]]; do
		echo "$client_num: invalid selection. Enter a listed number or b to go back."
		read -rp "Client (number or b to go back): " client_num
		[[ "$client_num" =~ ^[bB]$ ]] && return 1
	done
	client=$(tail -n +2 /etc/openvpn/server/easy-rsa/pki/index.txt | grep "^V" | cut -d '=' -f 2 | sed -n "$client_num"p)
}

confirm_revoke_client() {
	if [ "$assume_yes" != 1 ]; then
		echo
		read -rp "Confirm $client revocation? [y/N]: " revoke
		until [[ "$revoke" =~ ^[yYnN]*$ ]]; do
			echo "$revoke: invalid selection."
			read -rp "Confirm $client revocation? [y/N]: " revoke
		done
	else
		revoke=y
	fi
}

print_revoke_client() {
	echo
	echo "Revoking $client..."
}

remove_client_conf() {
	get_export_dir
	ovpn_file="$export_dir$client.ovpn"
	if [ -f "$ovpn_file" ]; then
		echo "Removing $ovpn_file..."
		rm -f "$ovpn_file"
	fi
	rm -f "$export_dir$client-udp.ovpn" "$export_dir$client-tcp.ovpn"
}

revoke_client_ovpn() {
	cd /etc/openvpn/server/easy-rsa/ || return 1
	(
		set -x
		./easyrsa --batch revoke "$client" >/dev/null 2>&1 || exit 1
		./easyrsa --batch --days="${cert_days:-825}" gen-crl >/dev/null 2>&1 || exit 1
	) || { echo "Failed to revoke the certificate or generate a new CRL; the existing CRL was preserved."; return 1; }
	local crl_tmp
	crl_tmp=$(mktemp /etc/openvpn/server/crl.pem.XXXXXX) || return 1
	install -o nobody -g "$group_name" -m 640 /etc/openvpn/server/easy-rsa/pki/crl.pem "$crl_tmp" || { rm -f "$crl_tmp"; return 1; }
	mv -f "$crl_tmp" /etc/openvpn/server/crl.pem || { rm -f "$crl_tmp"; return 1; }
	rm -f /etc/openvpn/server/easy-rsa/pki/reqs/"$client".req
	rm -f /etc/openvpn/server/easy-rsa/pki/private/"$client".key
	if [ -f /etc/openvpn/server/client-auth.db ]; then
		local tmp
		tmp=$(mktemp /etc/openvpn/server/client-auth.db.XXXXXX) || exit 1
		awk -F '\t' -v cn="$client" '$1 != cn' /etc/openvpn/server/client-auth.db > "$tmp"
		chown root:"$group_name" "$tmp"; chmod 640 "$tmp"
		mv -f "$tmp" /etc/openvpn/server/client-auth.db
	fi
	rm -f /etc/openvpn/server/client-limits/"$client"
	rm -f /etc/openvpn/server/client-limit-state/"$client".*.session
	rm -f "/etc/openvpn/server/auth-failures/$client" "/etc/openvpn/server/auth-failures/$client".*
	rm -f "/etc/openvpn/server/auth-success/$client".*
	remove_client_conf
}

print_client_revoked() {
	echo
	echo "$client revoked!"
}

print_client_revocation_aborted() {
	echo
	echo "$client revocation aborted!"
}

confirm_remove_ovpn() {
	if [ "$assume_yes" != 1 ]; then
		echo
		read -rp "Confirm OpenVPN removal? [y/N]: " remove
		until [[ "$remove" =~ ^[yYnN]*$ ]]; do
			echo "$remove: invalid selection."
			read -rp "Confirm OpenVPN removal? [y/N]: " remove
		done
	else
		remove=y
	fi
}

print_remove_ovpn() {
	echo
	echo "Removing OpenVPN, please wait..."
}

disable_ovpn_service() {
	if [ "$os" != "openSUSE" ]; then
		[ ! -f /etc/openvpn/server/server-tcp.conf ] || systemctl disable --now openvpn-server@server-tcp.service
		systemctl disable --now openvpn-server@server.service
	else
		[ ! -f /etc/openvpn/server/server-tcp.conf ] || systemctl disable --now openvpn@server-tcp.service
		systemctl disable --now openvpn@server.service
	fi
	rm -rf /etc/systemd/system/openvpn-server@server.service.d /etc/systemd/system/openvpn-server@server-tcp.service.d
	rm -rf /etc/systemd/system/openvpn@server.service.d /etc/systemd/system/openvpn@server-tcp.service.d
	systemctl daemon-reload
}

remove_sysctl_rules() {
	local target backup marker previous_state
	for target in /etc/sysctl.d/99-openvpn-forward.conf /etc/sysctl.d/99-openvpn-optimize.conf; do
		case "$target" in
			/etc/sysctl.d/99-openvpn-forward.conf)
				backup="/etc/openvpn/server/previous-forward-config"
				marker="/etc/openvpn/server/previous-forward-config-state"
				;;
			*)
				backup="/etc/openvpn/server/previous-optimize-config"
				marker="/etc/openvpn/server/previous-optimize-config-state"
				;;
		esac
		if [ -r "$marker" ]; then
			read -r previous_state < "$marker"
			case "$previous_state" in
				present) cp -p "$backup" "$target" || { echo "Warning: could not restore $target." >&2; return 1; } ;;
				absent) rm -f "$target" ;;
				*) echo "Warning: invalid sysctl backup state for $target." >&2; return 1 ;;
			esac
		else
			# Compatibility with older installs that did not record pre-existing files.
			rm -f "$target"
		fi
	done
	# Restore only values changed by this installer. Never blindly disable forwarding:
	# GRE, Backhaul, WireGuard, IPsec, containers or other routed services may need it.
	if [ -r /etc/openvpn/server/previous-ip-forward ]; then
		local previous_ipv4
		read -r previous_ipv4 < /etc/openvpn/server/previous-ip-forward
		[[ "$previous_ipv4" =~ ^[01]$ ]] && sysctl -w "net.ipv4.ip_forward=$previous_ipv4" >/dev/null || true
	fi
	if [ -r /etc/openvpn/server/previous-ipv6-forward ]; then
		local previous_ipv6
		read -r previous_ipv6 < /etc/openvpn/server/previous-ipv6-forward
		[[ "$previous_ipv6" =~ ^[01]$ ]] && sysctl -w "net.ipv6.conf.all.forwarding=$previous_ipv6" >/dev/null || true
	fi
	if [ -r /etc/openvpn/server/previous-tcp-tuning ]; then
		local previous_qdisc previous_congestion
		{
			read -r previous_qdisc
			read -r previous_congestion
		} < /etc/openvpn/server/previous-tcp-tuning
		[[ "$previous_qdisc" =~ ^[A-Za-z0-9_-]+$ ]] && sysctl -w "net.core.default_qdisc=$previous_qdisc" >/dev/null || true
		[[ "$previous_congestion" =~ ^[A-Za-z0-9_-]+$ ]] && sysctl -w "net.ipv4.tcp_congestion_control=$previous_congestion" >/dev/null || true
	fi
}
remove_rclocal_rules() {
	local marker="/etc/openvpn/server/previous-rc-local-state" backup="/etc/openvpn/server/previous-rc-local" previous_state
	if [ -r "$marker" ]; then
		read -r previous_state < "$marker"
		case "$previous_state" in
			present) cp -p "$backup" /etc/rc.local || { echo "Warning: could not restore /etc/rc.local." >&2; return 1; } ;;
			absent) rm -f /etc/rc.local ;;
			*) echo "Warning: invalid /etc/rc.local backup state." >&2; return 1 ;;
		esac
	else
		# Compatibility with older installs that did not save the original file.
		local ipt_cmd="systemctl restart openvpn-iptables.service"
		if [ -f /etc/rc.local ] && grep -qs "$ipt_cmd" /etc/rc.local; then
			sed --follow-symlinks -i "/^$ipt_cmd/d" /etc/rc.local
		fi
	fi
}

print_ovpn_removed() {
	echo
	echo "OpenVPN removed!"
}

print_ovpn_removal_aborted() {
	echo
	echo "OpenVPN removal aborted!"
}

ovpnsetup() {

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

if [ "${BASH_SOURCE[0]}" = "-" ] && [ ! -t 0 ]; then
	echo "Do not pipe this installer into bash; download it to a file and run it from an interactive SSH terminal." >&2
	exit 1
fi

OVPN_CONF="/etc/openvpn/server/server.conf"

auto=0
vpn_cidr="10.8.0.0/24"
vpn_network="10.8.0.0"
vpn_netmask="255.255.255.0"
tcp_cidr="10.9.0.0/24"
tcp_network="10.9.0.0"
tcp_netmask="255.255.255.0"
cert_days=825
password_min_length=12
auth_attempt_limit=5
auth_lockout_seconds=900
if [ -r /etc/openvpn/server/auth-password-min-length ]; then
	read -r saved_password_min_length < /etc/openvpn/server/auth-password-min-length
	[[ "$saved_password_min_length" =~ ^[0-9]+$ && "$saved_password_min_length" -ge 12 && "$saved_password_min_length" -le 64 ]] && password_min_length="$saved_password_min_length"
fi
if [ -r /etc/openvpn/server/auth-lockout-policy ]; then
	read -r saved_attempts saved_lockout_seconds < /etc/openvpn/server/auth-lockout-policy
	[[ "$saved_attempts" =~ ^[0-9]+$ && "$saved_attempts" -ge 1 && "$saved_attempts" -le 20 ]] && auth_attempt_limit="$saved_attempts"
	[[ "$saved_lockout_seconds" =~ ^[0-9]+$ && "$saved_lockout_seconds" -ge 60 && "$saved_lockout_seconds" -le 86400 ]] && auth_lockout_seconds="$saved_lockout_seconds"
fi
if [ -r /etc/openvpn/server/cert-validity-days ]; then
	read -r saved_cert_days < /etc/openvpn/server/cert-validity-days
	[[ "$saved_cert_days" =~ ^[0-9]+$ && "$saved_cert_days" -ge 30 && "$saved_cert_days" -le 36500 ]] && cert_days="$saved_cert_days"
fi
assume_yes=0
change_port_action=0
requested_port=""
add_client=0
export_client=0
list_clients=0
revoke_client=0
remove_ovpn=0
public_ip=""
listen_addr=""
server_addr=""
server_proto=""
server_port=""
first_client_name=""
first_client_auth=0
first_client_username=""
first_client_password=""
unsanitized_client=""
client=""
dns=""
dns1=""
dns2=""

parse_args "$@"
check_args

# Help and argument validation must work before root, OS, and TUN checks.
check_root
check_shell
check_kernel
check_os
check_os_ver
check_tun
load_installed_settings || exiterr "Could not read the installed OpenVPN network configuration."

if [ "$add_client" = 1 ]; then
	show_header
	echo
	build_client_config || exiterr "Could not create the client certificate."
	new_client || exiterr "Could not export the client profile."
	print_client_action added
	exit 0
fi

if [ "$export_client" = 1 ]; then
	show_header
	new_client || exiterr "Could not export the client profile."
	print_client_action exported
	exit 0
fi

if [ "$list_clients" = 1 ]; then
	show_header
	print_check_clients
	check_clients || exit 1
	echo
	show_clients
	print_client_total
	exit 0
fi

if [ "$revoke_client" = 1 ]; then
	show_header
	confirm_revoke_client
	if [[ "$revoke" =~ ^[yY]$ ]]; then
		print_revoke_client
		revoke_client_ovpn || exiterr "Client revocation did not complete successfully."
		print_client_revoked
		exit 0
	else
		print_client_revocation_aborted
		exit 1
	fi
fi

if [ "$change_port_action" = 1 ]; then
	show_header
	change_openvpn_port "$requested_port" || exiterr "OpenVPN port change failed; inspect the messages above and verify service/firewall state."
	exit 0
fi

if [ "$remove_ovpn" = 1 ]; then
	show_header
	confirm_remove_ovpn
	if [[ "$remove" =~ ^[yY]$ ]]; then
		print_remove_ovpn
		remove_firewall_rules
		disable_ovpn_service
		remove_sysctl_rules || exiterr "Could not restore prior sysctl configuration; backups remain in /etc/openvpn/server."
		remove_rclocal_rules || exiterr "Could not restore /etc/rc.local; backups remain in /etc/openvpn/server."
		remove_pkgs || exiterr "OpenVPN package removal failed; inspect the package manager output."
		print_ovpn_removed
		exit 0
	else
		print_ovpn_removal_aborted
		exit 1
	fi
fi

if [[ ! -e "$OVPN_CONF" ]]; then
	if ! select_initial_menu_option; then exit 0; fi
	check_nftables
	install_wget
	install_iproute
	show_welcome
	if [ "$auto" = 0 ]; then
		enter_server_address
	else
		if [ -n "$listen_addr" ]; then
			ip="$listen_addr"
		else
			detect_ip
		fi
		if [ -n "$server_addr" ]; then
			public_ip="$server_addr"
		else
			check_nat_ip
		fi
	fi
	detect_ipv6
	select_protocol
	select_subnets
	select_port
	select_dns
	select_routing_mode
	select_certificate_validity
	select_auth_policy
	enter_first_client_name
	select_first_client_auth
	select_first_client_limit
	show_config
	show_setup_ready
	check_firewall
	confirm_setup
	show_start_setup
	disable_limitnproc
	install_pkgs
	install_easyrsa
	create_pki_and_certs
	create_server_config
	save_auth_policy || exiterr "Could not save authentication policy."
	save_first_client_auth || exiterr "Could not save first-client authentication credentials."
	save_first_client_limit || exiterr "Could not save the first-client connection limit."
	update_sysctl || exiterr "Could not enable IP forwarding."
	create_firewall_rules || exiterr "Could not configure the firewall rules."
	if [ "$os" != "openSUSE" ]; then
		update_rclocal || exiterr "Could not configure firewall persistence."
	fi
	update_selinux || exiterr "Could not configure SELinux port access."
	create_client_common || exiterr "Could not create client connection templates."
	start_openvpn_service || exiterr "OpenVPN services failed to start; inspect systemctl status and journal logs."
	new_client || exiterr "Could not export the first client profile."
	finish_setup
	printf "\nPress Enter to open the management menu..."
	read -r _
fi
while true; do
		select_menu_option
		case "$option" in
			1)
				if enter_client_name; then
					if build_client_config && new_client; then
						print_client_action added
					else
						echo "Client creation failed; check the EasyRSA and export errors above."
					fi
				fi
			;;
			2)
				if check_clients && select_client_to export; then
					if new_client; then print_client_action exported; else echo "Client export failed."; fi
				fi
			;;
			3)
				print_check_clients
				if check_clients; then
					echo
					show_clients
					print_client_total
				fi
			;;
			4)
				if check_clients && select_client_to revoke; then
					confirm_revoke_client
					if [[ "$revoke" =~ ^[yY]$ ]]; then
						print_revoke_client
						if revoke_client_ovpn; then print_client_revoked; else echo "Client revocation failed; inspect the error above."; fi
					else
						print_client_revocation_aborted
					fi
				fi
			;;
			5) set_client_connection_limit ;;
			6) manage_client_authentication ;;
			7) change_openvpn_port ;;
			10) change_routing_mode ;;
			11) show_server_configuration ;;
			13) change_dns_settings ;;
			12) manage_auth_lockout_policy ;;
			14)
				install_mcp_manager || echo "MCP installation failed; see the error above."
			;;
			8)
				confirm_remove_ovpn
				if [[ "$remove" =~ ^[yY]$ ]]; then
					print_remove_ovpn
					remove_firewall_rules
					disable_ovpn_service
					remove_sysctl_rules || exiterr "Could not restore prior sysctl configuration; backups remain in /etc/openvpn/server."
					remove_rclocal_rules || exiterr "Could not restore /etc/rc.local; backups remain in /etc/openvpn/server."
					remove_pkgs || exiterr "OpenVPN package removal failed; inspect the package manager output."
					print_ovpn_removed
					exit 0
				else
					print_ovpn_removal_aborted
				fi
			;;
			9)
				read -rp "Exit OpenVPN Manager? [y/N]: " exit_answer
				[[ "$exit_answer" =~ ^[yY]$ ]] && exit 0
			;;
		esac
	done
}

## Defer setup until we have the complete script
ovpnsetup "$@"

exit 0
