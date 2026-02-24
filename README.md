# Azure Files Monitoring and Audit Demo

## Overview
This repository provides a **hands-on demonstration of monitoring and auditing Azure Files** using **Azure Monitor** and **Diagnostic settings**, aligned with Microsoft Learn guidance.

The demo generates **Azure Files data-plane activity** (file and directory operations) so that **Azure Monitor resource logs** can be collected and analyzed in a **Log Analytics workspace** and optionally consumed by **Microsoft Sentinel**.

---

## What This Demo Demonstrates
This repository demonstrates how Azure Files integrates with the Azure monitoring platform:

- **Azure Monitor**
  - Centralized collection of metrics and logs
- **Resource logs (Azure Files)**
  - File and directory operations (data plane)
- **Diagnostic settings**
  - Routing logs to supported destinations
- **Log Analytics workspace**
  - Query and analysis using Kusto Query Language (KQL)
- **Microsoft Sentinel (optional)**
  - Security monitoring and investigation scenarios

The focus is on **observability and auditability**, not performance benchmarking.

---

## Azure Monitor Data Types Used

This demo specifically targets **Azure Monitor logs**, not metrics.

| Data type | Description |
|---------|-------------|
| **Resource logs** | Emitted by Azure Files to record file service operations |
| **Metrics** | Available but not the focus of this demo |
| **Activity log** | Control-plane operations only (not file access) |

> Azure Files file access events are **resource logs**, collected only when **Diagnostic settings** are configured.

---

## High-Level Architecture
```text
PowerShell (Az.Storage)
   |
   v
Azure Storage Account
   └── Azure Files (File service)
         └── File share
               └── Directories and files
                     |
                     v
Azure Monitor Diagnostic settings
                     |
                     v
Log Analytics workspace
                     |
                     v
KQL queries / Workbooks / Alerts
                     |
                     v
Microsoft Sentinel (optional)