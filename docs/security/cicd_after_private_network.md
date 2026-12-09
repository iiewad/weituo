# 私网化之后的 CI/CD 改造

> 背景：ECS 收进私网 / 只允许 VPN 或白名单后，GitHub Actions 的 CD 会断。
> 结论：CI 不受影响；CD 和 Let's Encrypt 证书需要改。

---

## 一、会断在哪

| 环节 | 现状 | 私网化后 |
|---|---|---|
| CI（测试） | GitHub 托管 runner 跑 `bin/ci` + MySQL service | 不受影响 |
| CD（部署） | `cd.yml` 用 SSH 连 `114.55.140.147` 跑 `kamal redeploy` | **连不上**，GitHub runner 不在 VPC 内 |
| HTTPS 证书 | Kamal proxy 用 Let's Encrypt HTTP-01 | **无法验证**，公网 80 不再可达 |
| 镜像拉取 | ECS 从阿里云 ACR 拉 | 私网 ECS 需要 NAT 或 ACR 内网 endpoint |
| MCP | 公网 `POST /mcp` | 需要单独入口，否则云端 Agent 调不到 |

---

## 二、推荐：VPC 内自托管 GitHub Runner

这是改动最小、最稳的方式：GitHub 不需要连进来，Runner 主动出网去 GitHub 领任务。

### 架构

    GitHub Actions（云端）
          ↑ 出站 443（Runner 主动拉任务）
    VPC 内小 ECS（self-hosted runner）
          ↓ SSH 22（私网）
    应用 ECS（私网，Kamal 目标）
          ↓ 出站 443
    阿里云 ACR / GitHub / 系统更新（经 NAT）

### 需要改的文件

1. `.github/workflows/cd.yml`
   - `runs-on: ubuntu-24.04` → `runs-on: [self-hosted, vpc]`
   - 其余步骤（setup-ruby、kamal、ssh-agent、redeploy）基本不变。
2. `config/deploy.yml`
   - `servers.web` 从公网 IP 改为应用 ECS 的私网 IP。
   - `proxy.host` 改为内部域名；`proxy.ssl` 需要重新设计（见第四节）。
3. 安全组
   - Runner → 应用 ECS：只放 22（或 Kamal 使用的 SSH 端口）。
   - Runner：不放任何入站；出站 443 到 GitHub / ACR / 系统更新。
   - 应用 ECS：只放 Runner 与 VPN 网段。
4. NAT 网关
   - 私网 Runner 和应用 ECS 都需要出站：拉 GitHub Actions、拉 ACR 镜像、系统更新。
   - 没有 NAT 就配 ACR 内网 endpoint，但 GitHub 仍需要出站。

### Runner 安全

- 只给私有仓库用，不要接公开 PR 的 workflow；
- 使用 protected branch / environment 限制谁能触发；
- 尽量用 ephemeral runner（每次任务后销毁）；
- Runner 上不要放长期云账号 AK，GitHub secrets 按 job 注入；
- Runner 只装 Docker、Ruby、Kamal、GitHub runner，不跑其他业务。

---

## 三、备选方案

| 方案 | 做法 | 评价 |
|---|---|---|
| 阿里云 Cloud Assistant / OOS | GitHub job 调阿里云 API，在应用 ECS 上执行部署脚本 | 不用 Runner，但要改 CD 逻辑，Kamal 不一定直接套 |
| Tailscale / WireGuard | GitHub runner 临时加入 tailnet，SSH 到 ECS | 改动小，但引入第三方网络；ephemeral 认证要管 |
| GitHub IP 白名单 | 安全组放行 GitHub Actions 出口 IP | 不推荐：范围大、会变，等于把 SSH 又暴露到公网 |
| 公网堡垒机 + OIDC | SSH 只进堡垒机，短期证书再进 ECS | 最复杂，适合大团队 |

**建议：优先自托管 Runner；不想维护 Runner 再考虑 Cloud Assistant。**

---

## 四、HTTPS 证书怎么办

ECS 没有公网 80 后，Kamal proxy 的 Let's Encrypt HTTP-01 会失败。三条路：

1. **ALB / Nginx 终止 TLS**（推荐）
   - 在阿里云 SSL 证书服务申请证书（可用 DNS-01），挂在 ALB 或 Nginx 上；
   - 应用只监听 HTTP/私网，Kamal proxy 关闭自动 SSL；
   - 管理后台与 MCP 用不同域名/入口。
2. **内部 CA / 自签证书**
   - 学校设备安装根证书；
   - 适合完全内网，但每台设备要装一次，访客/新设备麻烦。
3. **保留公网 80 只给 ACME**
   - 只放行 Let's Encrypt 验证路径，其他全部拒绝；
   - 仍然暴露一个小口子，不如方案 1 干净。

---

## 五、改造清单

- [ ] 创建 VPC 内 Runner ECS（2C4G 足够），不放公网入站；
- [ ] 安装 GitHub self-hosted runner，注册到仓库，打 `vpc` 标签；
- [ ] Runner 安装 Docker、Ruby、Kamal、buildx；
- [ ] 修改 `cd.yml` 的 `runs-on`；
- [ ] 修改 `deploy.yml` 的服务器私网 IP；
- [ ] 配 NAT 网关或 ACR 内网 endpoint；
- [ ] 配 ALB/Nginx 证书，关闭 Kamal 自动 SSL；
- [ ] 跑一次 `kamal redeploy` 验证；
- [ ] 验证 MCP 公网入口与后台 VPN 入口互不影响；
- [ ] 把 Runner 加入监控与补丁计划。

---

## 六、成本与工作量

| 项目 | 估算 |
|---|---|
| Runner ECS（2C4G） | 1,000 – 2,500 / 年 |
| NAT 网关 + 流量 | 1,200 – 4,000 / 年 |
| ALB / 证书 | 0 – 3,000 / 年（视规格与证书） |
| 改造人力 | 2–3 人天 |

具体以阿里云控制台报价为准。

---

## 七、结论

不是「不能做 CI/CD」，而是 **CD 的执行位置要从 GitHub 云端搬到 VPC 内**。CI 仍然在 GitHub 跑；CD 用自托管 Runner 或 Cloud Assistant；证书从 HTTP-01 换成 DNS-01 / ALB / 内部 CA。
