# 1. Required Provider Setup
terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.0"
    }
  }
}

provider "azurerm" {
  features {}
  skip_provider_registration = false
}

# 2. Resource Group
resource "azurerm_resource_group" "global_rg" {
  name     = "rg-global-app-prod"
  location = "West US"
}

# 3. Random Suffix for Unique Naming
resource "random_integer" "suffix" {
  min = 10000
  max = 99999
}

# 4. Cosmos DB Account (Provisioned Mode)
resource "azurerm_cosmosdb_account" "global_db" {
  name                = "cosmos-global-app-${random_integer.suffix.result}"
  location            = azurerm_resource_group.global_rg.location
  resource_group_name = azurerm_resource_group.global_rg.name
  offer_type          = "Standard"
  kind                = "GlobalDocumentDB"

  consistency_policy {
    consistency_level = "Session"
  }

  geo_location {
    location          = "West US"
    failover_priority = 0
  }

  geo_location {
    location          = "Central US"
    failover_priority = 1
  }
}

# 5. The SQL Database
resource "azurerm_cosmosdb_sql_database" "main" {
  name                = "global-db"
  resource_group_name = azurerm_resource_group.global_rg.name
  account_name        = azurerm_cosmosdb_account.global_db.name
  throughput          = 400
}
# 1. Log Analytics (Required for Container Apps to show us logs)
resource "azurerm_log_analytics_workspace" "logs" {
  name                = "log-global-app"
  location            = azurerm_resource_group.global_rg.location
  resource_group_name = azurerm_resource_group.global_rg.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
}

# 2. Container App Environment 
resource "azurerm_container_app_environment" "app_env" {
  name                       = "env-global-app"
  location                   = azurerm_resource_group.global_rg.location
  resource_group_name        = azurerm_resource_group.global_rg.name
  log_analytics_workspace_id = azurerm_log_analytics_workspace.logs.id
}

# 3. The Container App itself
resource "azurerm_container_app" "web_app" {
  name                         = "ca-global-web"
  container_app_environment_id = azurerm_container_app_environment.app_env.id
  resource_group_name          = azurerm_resource_group.global_rg.name
  revision_mode                = "Single"

  template {
    container {
      name   = "hello-world-app"
      image  = "mcr.microsoft.com/azuredocs/containerapps-helloworld:latest"
      cpu    = 0.25
      memory = "0.5Gi"
      
      env {
        name  = "COSMOS_DB_ENDPOINT"
        value = azurerm_cosmosdb_account.global_db.endpoint
      }
    }
  }

  ingress {
    external_enabled = true
    target_port      = 80
    traffic_weight {
      percentage      = 100
      latest_revision = true
    }
  }
}
output "website_url" {
  value = "https://${azurerm_container_app.web_app.ingress[0].fqdn}"
  description = "The public URL of your global web application"
}


# 1. Traffic Manager Profile 
resource "azurerm_traffic_manager_profile" "global_tm" {
  name                   = "tm-global-app-${random_integer.suffix.result}"
  resource_group_name    = azurerm_resource_group.global_rg.name
  traffic_routing_method = "Performance" # Routes users to the fastest region

  dns_config {
    relative_name = "global-entry-${random_integer.suffix.result}"
    ttl           = 60
  }

  monitor_config {
    protocol                     = "HTTPS"
    port                         = 443
    path                         = "/"
    interval_in_seconds          = 30
    timeout_in_seconds           = 10
    tolerated_number_of_failures = 3
  }
}

# 2. The Endpoint 
resource "azurerm_traffic_manager_external_endpoint" "web_endpoint" {
  name               = "endpoint-west-us"
  profile_id         = azurerm_traffic_manager_profile.global_tm.id
  target             = azurerm_container_app.web_app.ingress[0].fqdn
  weight             = 100
  endpoint_location  = "West US"
}

# 3. Output the NEW Global DNS URL
output "global_dns_url" {
  value = "http://${azurerm_traffic_manager_profile.global_tm.fqdn}"
}