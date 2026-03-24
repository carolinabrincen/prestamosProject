#!/bin/bash

################################################################################
# Script de Configuración Inicial de Servidor Ubuntu IONOS
# Descripción: Realiza configuración de seguridad y dependencias
# Versión: 1.0
# Uso: sudo bash init-server.sh
################################################################################

set -e

# Colores para output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Funciones de utilidad
print_header() {
    echo -e "${BLUE}========================================${NC}"
    echo -e "${BLUE}$1${NC}"
    echo -e "${BLUE}========================================${NC}"
}

print_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

print_error() {
    echo -e "${RED}✗ $1${NC}"
}

print_warning() {
    echo -e "${YELLOW}⚠ $1${NC}"
}

# Verificar si se ejecuta como root
if [[ $EUID -ne 0 ]]; then
   print_error "Este script debe ejecutarse como root (usa: sudo)"
   exit 1
fi

print_header "Configuración Inicial de Servidor Ubuntu IONOS"

# 1. Actualizar sistema
print_header "Paso 1: Actualizar Sistema"
apt-get update
apt-get upgrade -y
print_success "Sistema actualizado"

# 2. Instalar herramientas esenciales
print_header "Paso 2: Instalar Herramientas Esenciales"
apt-get install -y \
    curl \
    wget \
    git \
    htop \
    vim \
    nano \
    build-essential \
    openssl \
    ssl-cert

print_success "Herramientas esenciales instaladas"

# 3. Configurar Firewall
print_header "Paso 3: Configurar UFW Firewall"
ufw --force enable
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp     # SSH
ufw allow 80/tcp     # HTTP
ufw allow 443/tcp    # HTTPS
ufw allow 3306/tcp   # MySQL (solo desde localhost en producción)
ufw allow 5432/tcp   # PostgreSQL alternativo
print_success "Firewall UFW configurado"

# 4. Instalar Nginx
print_header "Paso 4: Instalar y Configurar Nginx"
apt-get install -y nginx
systemctl enable nginx
systemctl start nginx
print_success "Nginx instalado y habilitado"

# 5. Instalar MySQL
print_header "Paso 5: Instalar MySQL Server"
apt-get install -y mysql-server mysql-client
systemctl enable mysql
systemctl start mysql
print_success "MySQL Server instalado"

# 6. Instalar .NET Core Runtime
print_header "Paso 6: Instalar .NET Core Runtime"
wget https://dot.net/v1/dotnet-install.sh -O dotnet-install.sh
chmod +x dotnet-install.sh
./dotnet-install.sh --channel 7.0
rm dotnet-install.sh

# Agregar .NET al PATH
cat >> /etc/profile.d/dotnet.sh << 'EOF'
export DOTNET_ROOT=$HOME/.dotnet
export PATH=$PATH:$DOTNET_ROOT:$DOTNET_ROOT/tools
EOF

source /etc/profile.d/dotnet.sh
print_success ".NET Core Runtime instalado"

# 7. Instalar Docker (opcional)
print_header "Paso 7: Instalar Docker"
apt-get install -y apt-transport-https ca-certificates curl gnupg lsb-release
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /usr/share/keyrings/docker-archive-keyring.gpg
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/docker-archive-keyring.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
systemctl enable docker
systemctl start docker
print_success "Docker instalado"

# 8. Crear usuario de aplicación
print_header "Paso 8: Crear Usuario de Aplicación"
if id "appuser" &>/dev/null; then
    print_warning "Usuario 'appuser' ya existe"
else
    useradd -m -s /bin/bash appuser
    usermod -aG docker appuser
    print_success "Usuario 'appuser' creado"
fi

# 9. Crear directorios necesarios
print_header "Paso 9: Crear Estructura de Directorios"
mkdir -p /var/www/prestamos-api
mkdir -p /backups/mysql
mkdir -p /home/ubuntu/scripts
mkdir -p /home/ubuntu/logs
chown -R appuser:appuser /var/www/prestamos-api
chown -R appuser:appuser /backups/mysql
chmod 755 /home/ubuntu/scripts
print_success "Directorios creados"

# 10. Configurar SSH seguro
print_header "Paso 10: Configurar SSH Seguro"
cp /etc/ssh/sshd_config /etc/ssh/sshd_config.backup

# Descomenta y configura estos parámetros en /etc/ssh/sshd_config
sed -i 's/#PermitRootLogin yes/PermitRootLogin no/' /etc/ssh/sshd_config
sed -i 's/#PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config
sed -i 's/X11Forwarding yes/X11Forwarding no/' /etc/ssh/sshd_config

systemctl restart ssh
print_success "SSH configurado de forma segura"

# 11. Instalar Fail2Ban (protección contra ataques de fuerza bruta)
print_header "Paso 11: Instalar Fail2Ban"
apt-get install -y fail2ban
systemctl enable fail2ban
systemctl start fail2ban
print_success "Fail2Ban instalado"

# 12. Crear usuario de respaldo MySQL
print_header "Paso 12: Crear Usuario de Respaldo MySQL"
mysql -u root << MYSQL_COMMANDS
CREATE USER IF NOT EXISTS 'backup_user'@'localhost' IDENTIFIED BY 'secure_backup_password';
GRANT SELECT, LOCK TABLES, SHOW VIEW, EVENT ON *.* TO 'backup_user'@'localhost';
FLUSH PRIVILEGES;
MYSQL_COMMANDS
print_success "Usuario de respaldo MySQL creado"

# 13. Configurar cron para respaldos
print_header "Paso 13: Configurar Cron para Respaldos Automáticos"
# Este paso requiere que el script backup-db.sh esté en /home/ubuntu/scripts/
CRON_JOB="0 2 * * * /home/ubuntu/scripts/backup-db.sh >> /var/log/mysql_backup.log 2>&1"
(crontab -l 2>/dev/null | grep -v "backup-db.sh" ; echo "$CRON_JOB") | crontab -
print_success "Cron job configurado para 2:00 AM diariamente"

# 14. Crear certificado SSL autodelegado (para desarrollo)
print_header "Paso 14: Crear Certificado SSL (Autodelegado)"
mkdir -p /etc/nginx/ssl
openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout /etc/nginx/ssl/prestamos.key \
    -out /etc/nginx/ssl/prestamos.crt \
    -subj "/C=MX/ST=Estado/L=Ciudad/O=Prestamos/CN=prestamos.local"
print_success "Certificado SSL creado"

# 15. Mostrar resumen
print_header "CONFIGURACIÓN COMPLETADA"
echo -e "${GREEN}✓ Sistema actualizado${NC}"
echo -e "${GREEN}✓ Firewall habilitado${NC}"
echo -e "${GREEN}✓ Nginx instalado${NC}"
echo -e "${GREEN}✓ MySQL instalado${NC}"
echo -e "${GREEN}✓ .NET Core instalado${NC}"
echo -e "${GREEN}✓ Docker instalado${NC}"
echo -e "${GREEN}✓ SSH asegurado${NC}"
echo -e "${GREEN}✓ Fail2Ban activado${NC}"
echo -e "${GREEN}✓ Respaldos automatizados configurados${NC}"

print_header "PRÓXIMOS PASOS"
echo "1. Configurar variables en backup-db.sh con credenciales reales"
echo "2. Desplegar aplicación ASP.NET Core"
echo "3. Configurar Nginx como proxy inverso"
echo "4. Crear base de datos de producción"
echo "5. Configurar certificado SSL válido con Let's Encrypt"

print_header "INFORMACIÓN IMPORTANTE"
echo "Usuario de aplicación: appuser"
echo "Directorio de aplicación: /var/www/prestamos-api"
echo "Directorio de respaldos: /backups/mysql"
echo "Log de respaldos: /var/log/mysql_backup.log"
echo "Firewall: UFW (habilitado)"

exit 0