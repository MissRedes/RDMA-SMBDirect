# Inventario RDMA / SMB Direct

Script de PowerShell para auditar el estado de RDMA y SMB Direct en los servidores Windows Server habilitados de un dominio Active Directory.

El script consulta los equipos en paralelo mediante WinRM y genera informes CSV junto con un resumen en consola.

## Características

- Obtiene automáticamente los servidores Windows Server habilitados desde Active Directory.
- Consulta el estado RDMA de forma remota y paralela.
- Comprueba:
  - NetworkDirect.
  - Adaptadores compatibles y habilitados para RDMA.
  - SMB Server RDMA.
  - SMB Client RDMA.
  - Conexiones SMB Multichannel mediante RDMA.
  - Servidores accesibles o inaccesibles.
- Genera informes CSV para inventario, incidencias y resumen.
- Permite limitar temporalmente la ejecución para realizar pruebas.

## Requisitos

- Windows PowerShell 5.1 o PowerShell compatible.
- Permisos de lectura sobre Active Directory.
- Permiso del módulo `ActiveDirectory`.
- WinRM habilitado en los equipos destinatarios.
- Permisos de administrador local en los servidores consultados.
- Conectividad de red con los servidores.

Ejecutar PowerShell como usuario autorizado y comprobar WinRM:

```powershell
Test-WSMan <nombre-del-servidor>
