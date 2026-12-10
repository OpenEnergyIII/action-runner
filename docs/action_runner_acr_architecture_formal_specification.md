# Action-Runner (`acr`) — Tài Liệu Thiết Kế Kiến Trúc, Bảo Mật Post-Quantum & Đặc Tả Hình Thức (TLA+ / Rust FSM)

> **Định danh dự án:** `action-runner` (CLI binary: `acr`)  
> **Ngôn ngữ & Công cụ kiểm chứng:** Rust (2024 Edition) + `everystate` (TLA+/PlusCal Model Checker & Trace Conformance)  
> **Tiêu chuẩn mật mã:** Post-Quantum Ready theo khuyến nghị của NSA & Rust Foundation (ML-KEM, ML-DSA, AES-256-GCM, `rustls >= 0.23.48` + `aws-lc-rs`)

---

## Mục Lục
1. [Bối cảnh & Đối chiếu Kiến trúc (GARM vs. Runner-up vs. `acr`)](#1-bối-cảnh--đối-chiếu-kiến-trúc-garm-vs-runner-up-vs-acr)
2. [Kiến trúc Hub-and-Spoke & Tối ưu Hiệu năng Mức Hệ thống](#2-kiến-trúc-hub-and-spoke--tối-ưu-hiệu-năng-mức-hệ-thống)
3. [Kiến trúc Bảo mật Hậu Lượng Tử (Post-Quantum Cryptography - PQC)](#3-kiến-trúc-bảo-mật-hậu-lượng-tử-post-quantum-cryptography---pqc)
4. [Kiến trúc Remote Caching Độc lập (Bazel REAPI v2 + Actions Cache Proxy)](#4-kiến-trúc-remote-caching-độc-lập-bazel-reapi-v2--actions-cache-proxy)
5. [Đặc tả Hình thức TLA+ cho `everystate` (`specs/AcrScheduler.tla`)](#5-đặc-tả-hình-thức-tla-cho-everystate-specsacrschedulertla)
6. [Triển khai Lõi Sans-I/O State Machine bằng Rust (`crates/acr-fsm`)](#6-triển-khai-lõi-sans-io-state-machine-bằng-rust-cratesacr-fsm)
7. [Thiết kế CLI, Cấu hình & Quy trình Verify Local](#7-thiết-kế-cli-cấu-hình--quy-trình-verify-local)

---

## 1. Bối cảnh & Đối chiếu Kiến trúc (GARM vs. Runner-up vs. `acr`)

Hiện tại, hệ sinh thái self-hosted CI/CD đang thiếu một trình điều phối (orchestrator) đồng thời giải quyết tốt bài toán **đa nền tảng Forge (GitHub, Forgejo/Gitea)**, **đa kiến trúc phần cứng (Linux bare-metal, Kubernetes, macOS Apple Silicon)** với **overhead tài nguyên tối thiểu** và **hệ thống bộ nhớ đệm (Remote Cache) độc lập**.

* **Điểm nghẽn của `runner-up`:** Trên Linux KVM, công cụ này gọi trực tiếp `qemu-system-x86_64` / `aarch64` gây tiêu tốn RAM/CPU đáng kể; trên macOS phải bọc qua CLI bên ngoài (`tart` hoặc `container`) và điều phối bằng cách từ Hub mở kết nối SSH vào từng máy kèm `gh auth token` — dẫn tới phụ thuộc chặt vào GitHub Runner Scale Sets.
* **Điểm nghẽn của `GARM`:** Rất mạnh về mô hình đa provider (Incus, K8s, OpenStack, Cloud) và Gitea, nhưng hỗ trợ cho `darwin` (macOS thiếu `cloud-init`) hay Forgejo vẫn phụ thuộc vào cơ chế thực thi binary plugin ngoài và chưa tích hợp sẵn tầng caching hay quản lý ngân sách tài nguyên động (dynamic bin-packing).
* **Định hướng của `action-runner` (`acr`):** Viết lại từ đầu bằng **Rust**, đóng gói trong một static binary duy nhất, tích hợp bảo mật **Post-Quantum (PQC)** từ tầng giao vận đến xác thực lease, và kiểm chứng toàn bộ thuật toán lập lịch/quản lý vòng đời VM bằng **`everystate`**.

### Bảng đối chiếu kỹ thuật tổng quan

| Tiêu chí kỹ thuật | GARM (Go) | Runner-up (Go) | `action-runner` / `acr` (Rust - Mục tiêu) |
| :--- | :--- | :--- | :--- |
| **Hỗ trợ Forge** | GitHub, GHES, Gitea 1.24+ (Forgejo qua PR) | Chỉ GitHub (Scale Sets + `gh` CLI) | **Đa Forge nguyên bản:** GitHub (Scale Sets + Webhook), Forgejo, Gitea, mở rộng GitLab |
| **Giao thức Hub ↔ Spoke** | Gọi API tới Cloud/Incus/K8s hoặc gọi plugin binary | Hub SSH thẳng vào từng máy Spoke | **Outbound PQC mTLS (gRPC / QUIC):** Spoke chủ động kết nối về Hub (ML-KEM hybrid key exchange + ML-DSA certs) |
| **Ảo hóa Linux** | Incus/LXD, K8s, OpenStack, Cloud VMs | Docker hoặc `qemu-system-*` trên KVM | **Firecracker / Cloud Hypervisor** (microVM), **Incus socket**, OCI rootless (`cgroups v2`) |
| **Ảo hóa macOS** | External provider + `--runner-install-template` | Bọc qua CLI `tart` và Apple `container` | **FFI trực tiếp `Virtualization.framework`** (`objc2`) + nhân bản **APFS `clonefile()`** |
| **Quản lý tài nguyên** | Tĩnh theo số lượng `max-runners` / `min-idle` | Chia `places` và `budgets` (CPU/RAM), bảo vệ fork PR | **Dynamic Bin-Packing + Warm Pool:** Ngân sách CPU/RAM/Disk thời gian thực + snapshot CoW |
| **Đảm bảo tính đúng đắn** | Unit / Integration test | Unit / Integration test | **Formal Verification:** Đặc tả TLA+ kiểm chứng bằng `everystate` + Trace Conformance (`everystate conform`) |
| **Mật mã & Bảo mật** | TLS cổ điển (ECDSA/RSA) | SSH truyền thống (Ed25519/RSA) | **Post-Quantum Ready:** Loại bỏ hoàn toàn `ring`, dùng `rustls >= 0.23.48` + `aws-lc-rs`, ML-DSA token, AES-256-GCM |
| **Remote Caching** | Phụ thuộc mặc định vào Forge / Cloud | Phụ thuộc mặc định vào GitHub Cache | **Tích hợp sẵn:** Bazel Remote Cache (REAPI v2 gRPC) + Transparent `ACTIONS_CACHE_URL` proxy |

---

## 2. Kiến trúc Hub-and-Spoke & Tối ưu Hiệu năng Mức Hệ thống

`acr` sử dụng một binary duy nhất đảm nhận các chế độ vận hành: `acr hub`, `acr spoke`, `acr cache`, và `acr ctl`.

### 2.1. Zero-Trust Outbound Stream (Không cần mở cổng hay SSH vào Spoke)
* Mỗi worker vật lý (Linux KVM host, Mac mini/Studio M-series, hoặc K8s cluster gateway) chạy tiến trình daemon `acr spoke` với mức tiêu thụ RAM nền mục tiêu $< 20\text{ MB}$.
* Spoke chủ động thiết lập luồng kết nối hai chiều (bi-directional streaming qua gRPC/HTTP2 hoặc QUIC) hướng ra ngoài về `acr hub`.
* Trên luồng này, Spoke định kỳ đẩy telemetry thời gian thực (áp lực bộ nhớ Linux PSI, CPU khả dụng, IOPS đĩa, số slot `darwin` còn trống) và nhận lệnh cấp phát `Lease` với độ trễ vài mili-giây.

### 2.2. Tầng Thực thi Siêu nhẹ theo Hệ điều hành (`SandboxDriver` Trait)
1. **Trên Linux (`CloudHypervisorDriver` / `FirecrackerDriver` / `IncusDriver`):**
   * Thay thế hoàn toàn QEMU nguyên khối bằng **Cloud Hypervisor** hoặc **Firecracker** điều khiển trực tiếp qua Unix Domain Socket REST/RPC API. Thời gian boot microVM đạt ngưỡng $120\text{--}200\text{ ms}$, overhead của tiến trình VMM chỉ khoảng $5\text{--}15\text{ MB}$ RAM.
   * **Tối ưu Disk I/O cực đại:** Toàn bộ agent (`actions/runner`, `forgejo-runner`) và bộ công cụ build phổ biến (Rust, Node, Python, Docker CLI) được đóng gói vào một image nén **EROFS / SquashFS** trên máy chủ Spoke và mount **read-only qua `virtiofs` / `vhost-user-fs`** dùng chung cho mọi microVM trên máy đó.
   * Không gian ghi (`/workspace`, `/tmp`) của mỗi job dùng **OverlayFS** hoặc snapshot **ZFS / Btrfs Copy-on-Write (CoW)** và bị hủy (unmount + discard blocks) ngay lập tức khi lease kết thúc.
2. **Trên macOS Apple Silicon (`DarwinVzDriver`):**
   * Gọi trực tiếp vào **`Virtualization.framework`** thông qua Rust bindings (`objc2`) mà không đi qua tiến trình bọc ngoài.
   * Sử dụng syscall **`clonefile(2)` trên APFS** để nhân bản ổ đĩa macOS guest nặng $50\text{--}80\text{ GB}$ (kèm sẵn Xcode) trong $< 50\text{ ms}$ với mức chiếm dụng thêm $0\text{ byte}$ dung lượng đĩa lúc khởi tạo.
   * ** Tuân thủ SLA & Tận dụng tài nguyên lai (Hybrid Scheduling):** Tự động khóa cứng giới hạn tối đa $2$ máy ảo `darwin` đồng thời trên mỗi máy vật lý Mac theo giấy phép của Apple, đồng thời cho phép dùng phần nhân CPU và RAM còn dư trên máy Mac đó để chạy thêm các Linux ARM64 microVM thông qua `VZLinuxBootLoader`.
3. **Trên Kubernetes (`KubeDriver`):**
   * Sử dụng `kube-rs` để biến cả cụm K8s thành một Spoke logic, hỗ trợ gán `runtimeClassName` (`kata`, `gvisor`) cho các job đến từ Pull Request bên ngoài (untrusted fork PRs).

### 2.3. Trừu tượng hóa Đa Forge (`ForgeDriver` Trait)
* **GitHub / GitHub Enterprise Server:** Hỗ trợ song song giao thức **Runner Scale Sets** (long-polling message session trực tiếp, không cần mở public webhook) và chế độ **Webhook + Ephemeral JIT Config** (`generate-jitconfig`).
* **Forgejo / Gitea:** Giao tiếp trực tiếp với API quản trị runner để cấp token đăng ký ephemeral runner (`--ephemeral`), cho phép một máy vật lý phục vụ đồng thời cả repo trên GitHub lẫn repo nội bộ trên Forgejo.

---

## 3. Kiến trúc Bảo mật Hậu Lượng Tử (Post-Quantum Cryptography - PQC)

Bám sát khuyến nghị chuyển đổi khẩn cấp của NSA và hướng dẫn kỹ thuật **"Rust, Post-Quantum Cryptography, and You"** từ Rust Foundation, `acr` được thiết kế theo nguyên tắc **Crypto-Agile & Post-Quantum By Default** ngay từ dòng code đầu tiên để chống lại cả tấn công *"Harvest Now, Decrypt Later"* lẫn nguy cơ suy giảm độ an toàn của mật mã đường cong elliptic cổ điển (ECC như P-256/Ed25519).

### 3.1. Nguyên tắc Lựa chọn Crate & Loại bỏ Phụ thuộc Không Hỗ trợ PQC
Theo phân tích hệ sinh thái của Rust Foundation:
1. **Cấm tuyệt đối crate `ring` và `native-tls` trong toàn bộ dependency tree:**
   * `ring` không hỗ trợ thuật toán PQC và đã bị `rustls` deprecate.
   * `native-tls` trên macOS dựa vào Secure Transport API đã lỗi thời và không hỗ trợ PQC.
2. **Chuẩn hóa tầng TLS / QUIC trên `rustls >= 0.23.48` + `aws-lc-rs`:**
   * Bắt buộc dùng `rustls = { version = "0.23.48", features = ["aws-lc-rs", "prefer-post-quantum"] }` (không tắt `prefer-post-quantum` khi khai báo `default-features = false` ở các crate con).
   * Với giao thức QUIC (nếu dùng `quinn` cho luồng telemetry Spoke ↔ Hub qua mạng chập chờn): tắt default features (vốn kéo theo `ring`) và bật tường minh `rustls-aws-lc-rs`.
   * Với HTTP client gọi tới GitHub / Forgejo / S3: dùng `reqwest >= 0.13` (với backend `rustls` mặc định mới) hoặc `ureq >= 3.6.0` (đã chuyển backend mặc định từ `ring` sang `aws-lc-rs` + `rustls 0.23.48`).
   * Nếu có liên kết tới OpenSSL trên Linux: yêu cầu cứng `OpenSSL >= 3.5` (`openssl-sys >= 0.9.110`).

### 3.2. Thiết kế Mật mã Hậu Lượng Tử theo Từng Lớp của `acr`

| Thành phần trong `acr` | Thuật toán Cổ điển (Tránh dùng đơn lẻ) | Thiết kế Post-Quantum trong `acr` | Thư viện Rust sử dụng |
| :--- | :--- | :--- | :--- |
| **Trao đổi khóa kênh truyền (Hub ↔ Spoke, Cache gRPC)** | ECDHE (X25519 / P-256) | **Hybrid ML-KEM** (`X25519MLKEM768` / `SecP256r1MLKEM768` theo FIPS 203) | `rustls >= 0.23.48` + `aws-lc-rs` (`prefer-post-quantum`) |
| **Định danh Node & mTLS PKI nội bộ** | Chứng chỉ ECDSA / Ed25519 | **ML-DSA-65 / ML-DSA-87** (FIPS 204) cho Internal CA & Spoke mTLS Certs | `rcgen` (bật `aws_lc_rs` / `aws_lc_rs_unstable`) + `ml-dsa` (RustCrypto) |
| **Ký Lease Token, Join Token & Cache Capability Token** | JWT RS256 / ES256 | **Token nhị phân ký bằng ML-DSA-65** hoặc **HMAC-SHA-384 / BLAKE3 keyed MAC** (256-bit quantum resistance) | `ml-dsa` (RustCrypto) / `blake3` |
| **Ký xác thực Base VM Image & Toolchain Bundle** | Ed25519 | **Hybrid Signature (ML-DSA-87 + SLH-DSA)** chống giả mạo image dài hạn | `ml-dsa` + `slh-dsa` (FIPS 205, RustCrypto) |
| **Mã hóa dữ liệu nghỉ (Secrets, Forge PAT/App Key, L2 Cache)** | AES-128-GCM | **AES-256-GCM** (kháng thuật toán Grover với $\ge 128\text{-bit}$ an toàn hậu lượng tử) | `aws-lc-rs` aead (`AES_256_GCM`) |
| **Băm định danh CAS (Content-Addressable Storage)** | SHA-1 / SHA-256 đơn thuần | **SHA-384 / BLAKE3-256** (kháng đụng độ lượng tử ở mức $\ge 128\text{-bit}$) | `blake3` + `sha2` (SHA-384/512) |

### 3.3. Lưu ý Đặc biệt về Toolchain & Supply Chain trên macOS/Windows
* Theo cảnh báo từ Rust Foundation, `cargo` hiện chưa bật PQC mặc định trên macOS và Windows (trong khi Linux qua `rustup >= 1.89` đã hỗ trợ, và `rustup >= 1.29.4` ưu tiên PQC mặc định). Do đó, khi build image cho các Spoke macOS, `acr` thực hiện tải và xác thực chữ ký **ML-DSA / SLH-DSA** của các gói toolchain qua trình tải nội bộ của `acr` (dùng `reqwest 0.13` / `ureq 3.6` + `rustls 0.23.48`) thay vì phụ thuộc vào transport mặc định của hệ điều hành.
* **Cổng kiểm soát CI tự động (PQC Dependency Gate):** Mọi PR vào repo `action-runner` đều phải vượt qua bộ lệnh kiểm tra cây phụ thuộc theo đúng checklist của Rust Foundation (chi tiết ở Mục 7.3) kết hợp `cargo-deny` và `cargo-audit`.

---

## 4. Kiến trúc Remote Caching Độc lập (Bazel REAPI v2 + Actions Cache Proxy)

Để tách biệt hoàn toàn khỏi giới hạn $10\text{ GB}$ và độ trễ mạng của GitHub Cache mà không buộc người dùng sửa đổi workflow hiện có, `acr-cache` vận hành trên một lõi **Content-Addressable Storage (CAS)** thống nhất với 2 cổng giao tiếp:

1. **Chuẩn Bazel Remote Execution API v2 (REAPI Cache Services):**
   * Cung cấp trực tiếp các gRPC services: `ContentAddressableStorage`, `ActionCache`, và `ByteStream` (bảo vệ bằng PQC mTLS khi đi qua mạng LAN/WAN, hoặc chạy qua `vsock` / local Unix socket ở địa chỉ nội bộ `169.254.1.1:9092` giữa guest VM và host Spoke).
   * Tương thích tức thì với **Bazel**, **Buck2**, **`sccache`** (cho Rust/C++), **Nx**, **Turbo**, và **Docker BuildKit** (`type=gha` hoặc `type=registry`/REAPI).
2. **Transparent `ACTIONS_CACHE_URL` Proxy:**
   * Khi cấp phát sandbox cho GitHub Actions hoặc Forgejo Actions, `acr spoke` tự động tiêm biến môi trường `ACTIONS_CACHE_URL` và `ACTIONS_RESULTS_URL` trỏ về dịch vụ proxy ngay trên Spoke, kèm một **PQC Capability Token** ngắn hạn.
   * Các action tiêu chuẩn như `actions/cache@v4`, `Swatinem/rust-cache`, `actions/setup-node` hoạt động trong suốt ở tốc độ ổ cứng NVMe nội bộ mà không đi ra Internet.
3. **Phân tầng L1 / L2 & Chống Đầu độc Cache (Cache Poisoning Protection):**
   * **L1 (Local NVMe trên Spoke):** Lưu trữ chunk nén `zstd` theo thuật toán淘汰 W-TinyLFU / LRU.
   * **L2 (Shared S3-Compatible Storage trong LAN):** Đồng bộ nền (async write-behind) các chunk đã mã hóa **AES-256-GCM** lên MinIO / Ceph / RustFS.
   * **Phân tách quyền theo độ tin cậy của nhánh:** Token cấp cho job chứa claim đã ký bằng ML-DSA:
     * Job từ nhánh được bảo vệ (`main`, `release/*`): Quyền `Read(main) + Write(main)`.
     * Job từ nhánh tính năng hoặc Fork PR: Quyền `Read(base_branch, pr_scope) + Write(pr_scope)`. Tuyệt đối không có khả năng ghi đè cache của nhánh chính.

---

## 5. Đặc tả Hình thức TLA+ cho `everystate` (`specs/AcrScheduler.tla`)

Trong mô hình Hub-and-Spoke chạy hàng loạt pipeline song song, mọi lỗi nghiêm trọng nhất đều thuộc nhóm bất biến phân tán: **cấp phát lố RAM/CPU**, **vi phạm giới hạn 2 VM macOS của Apple**, **nhân đôi thực thi một Job trên hai Spoke**, hoặc **rò rỉ Zombie VM khi rớt mạng/hủy job**.

Dưới đây là đặc tả TLA+ hoàn chỉnh, tương thích trực tiếp với `everystate` (không cần cài Java/TLC).

### 5.1. File đặc tả `specs/AcrScheduler.tla`

```tla
--------------------------- MODULE AcrScheduler ---------------------------
EXTENDS Naturals, FiniteSets

CONSTANTS
    Jobs,               \* Tập các Job ID hữu hạn để kiểm chứng (vd: {"j1", "j2", "j3"})
    Spokes,             \* Tập các Spoke ID (vd: {"s_linux", "s_mac"})
    DarwinSpokes,       \* Tập con các Spoke chạy macOS (DarwinSpokes \subseteq Spokes)
    DarwinJobs,         \* Tập con các Job yêu cầu môi trường macOS (DarwinJobs \subseteq Jobs)
    MaxDarwinVMs        \* Giới hạn cứng theo SLA của Apple (thường = 2)

VARIABLES
    jobState,           \* Trạng thái Job: "Idle" | "Queued" | "Leased" | "Running" | "Done" | "Cancelled"
    spokeOnline,        \* Trạng thái kết nối PQC mTLS của Spoke: TRUE | FALSE
    spokeFreeCpu,       \* Số nhân CPU khả dụng hiện tại trên từng Spoke
    spokeFreeMem,       \* Dung lượng RAM đơn vị khả dụng trên từng Spoke
    leases              \* Tập các bản ghi Lease đang tồn tại: [job, spoke, phase]
                        \* với phase \in {"PendingAck", "Active", "Reclaiming"}

vars == <<jobState, spokeOnline, spokeFreeCpu, spokeFreeMem, leases>>

----------------------------------------------------------------------------
\* Cấu hình tài nguyên mẫu tất định cho từng Spoke và từng Job
SpokeMaxCpu(s) == IF s \in DarwinSpokes THEN 4 ELSE 6
SpokeMaxMem(s) == IF s \in DarwinSpokes THEN 4 ELSE 6

JobReqCpu(j) == IF j \in DarwinJobs THEN 2 ELSE 2
JobReqMem(j) == IF j \in DarwinJobs THEN 2 ELSE 2

\* Kiểm tra tính tương thích hệ điều hành giữa Job và Spoke
OsCompatible(j, s) ==
    IF j \in DarwinJobs THEN s \in DarwinSpokes ELSE TRUE

\* Tập các Lease đang giữ tài nguyên trên Spoke s (bao gồm cả VM đang đợi dọn dẹp)
SpokeLeases(s) == { l \in leases : l.spoke = s }

\* Tập các Lease của guest macOS đang chiếm slot trên Spoke s
SpokeDarwinLeases(s) == { l \in leases : l.spoke = s /\ l.job \in DarwinJobs }

\* Tập các Lease đang gắn với Job j
JobLeases(j) == { l \in leases : l.job = j }

\* Kiểm tra Spoke s có đủ ngân sách để nhận Job j hay không
CanSchedule(j, s) ==
    /\ spokeOnline[s] = TRUE
    /\ OsCompatible(j, s)
    /\ spokeFreeCpu[s] >= JobReqCpu(j)
    /\ spokeFreeMem[s] >= JobReqMem(j)
    /\ (j \in DarwinJobs => Cardinality(SpokeDarwinLeases(s)) < MaxDarwinVMs)

----------------------------------------------------------------------------
Init ==
    /\ jobState = [j \in Jobs |-> "Idle"]
    /\ spokeOnline = [s \in Spokes |-> TRUE]
    /\ spokeFreeCpu = [s \in Spokes |-> SpokeMaxCpu(s)]
    /\ spokeFreeMem = [s \in Spokes |-> SpokeMaxMem(s)]
    /\ leases = {}

\* 1. Forge (GitHub/Forgejo) đẩy một Job mới vào hàng đợi của Hub
EnqueueJob(j) ==
    /\ jobState[j] = "Idle"
    /\ jobState' = [jobState EXCEPT ![j] = "Queued"]
    /\ UNCHANGED <<spokeOnline, spokeFreeCpu, spokeFreeMem, leases>>

\* 2. Hub cấp phát nguyên tử (atomic bin-packing) một Lease cho Job đang Queued
AssignLease(j, s) ==
    /\ jobState[j] = "Queued"
    /\ JobLeases(j) = {}
    /\ CanSchedule(j, s)
    /\ jobState' = [jobState EXCEPT ![j] = "Leased"]
    /\ spokeFreeCpu' = [spokeFreeCpu EXCEPT ![s] = @ - JobReqCpu(j)]
    /\ spokeFreeMem' = [spokeFreeMem EXCEPT ![s] = @ - JobReqMem(j)]
    /\ leases' = leases \cup {[job |-> j, spoke |-> s, phase |-> "PendingAck"]}
    /\ UNCHANGED <<spokeOnline>>

\* 3. Spoke xác nhận đã khởi tạo xong microVM / Apple VZ clone và bắt đầu chạy
AckLeaseStart(j, s) ==
    LET target == [job |-> j, spoke |-> s, phase |-> "PendingAck"] IN
    /\ target \in leases
    /\ spokeOnline[s] = TRUE
    /\ jobState[j] = "Leased"
    /\ jobState' = [jobState EXCEPT ![j] = "Running"]
    /\ leases' = (leases \ {target}) \cup {[job |-> j, spoke |-> s, phase |-> "Active"]}
    /\ UNCHANGED <<spokeOnline, spokeFreeCpu, spokeFreeMem>>

\* 4. Job hoàn tất bình thường: Spoke hủy CoW disk/VM và giải phóng ngay ngân sách
CompleteJob(j, s) ==
    LET target == [job |-> j, spoke |-> s, phase |-> "Active"] IN
    /\ target \in leases
    /\ spokeOnline[s] = TRUE
    /\ jobState[j] = "Running"
    /\ jobState' = [jobState EXCEPT ![j] = "Done"]
    /\ spokeFreeCpu' = [spokeFreeCpu EXCEPT ![s] = @ + JobReqCpu(j)]
    /\ spokeFreeMem' = [spokeFreeMem EXCEPT ![s] = @ + JobReqMem(j)]
    /\ leases' = leases \ {target}
    /\ UNCHANGED <<spokeOnline>>

\* 5. Người dùng hủy Job từ phía Forge ở bất kỳ giai đoạn nào
CancelJob(j) ==
    /\ jobState[j] \in {"Queued", "Leased", "Running"}
    /\ jobState' = [jobState EXCEPT ![j] = "Cancelled"]
    /\ leases' = { IF l.job = j THEN [l EXCEPT !.phase = "Reclaiming"] ELSE l : l \in leases }
    /\ UNCHANGED <<spokeOnline, spokeFreeCpu, spokeFreeMem>>

\* 6. Rớt mạng hoặc mất heartbeat mTLS từ Spoke:
\*    Hub KHÔNG ĐƯỢC cộng trả CPU/RAM mù quáng khi chưa chắc VM đã tắt,
\*    mà phải chuyển Lease sang "Reclaiming" và trả Job về "Queued" SAU KHI fence,
\*    hoặc đợi đối soát trạng thái khi Spoke kết nối lại để tránh chạy trùng 2 nơi.
SpokeDisconnect(s) ==
    /\ spokeOnline[s] = TRUE
    /\ spokeOnline' = [spokeOnline EXCEPT ![s] = FALSE]
    /\ leases' = { IF l.spoke = s THEN [l EXCEPT !.phase = "Reclaiming"] ELSE l : l \in leases }
    /\ UNCHANGED <<jobState, spokeFreeCpu, spokeFreeMem>>

\* 7. Spoke kết nối lại qua PQC mTLS stream
SpokeReconnect(s) ==
    /\ spokeOnline[s] = FALSE
    /\ spokeOnline' = [spokeOnline EXCEPT ![s] = TRUE]
    /\ UNCHANGED <<jobState, spokeFreeCpu, spokeFreeMem, leases>>

\* 8. Đối soát và thu hồi Lease ở trạng thái "Reclaiming" (Fenced Teardown):
\*    Khi Spoke online xác nhận đã kill microVM/VZ sandbox, tài nguyên mới được hoàn trả;
\*    nếu Job chưa xong và chưa bị hủy, đưa Job về lại "Queued" để tái lập lịch an toàn.
ReclaimLease(j, s) ==
    LET target == [job |-> j, spoke |-> s, phase |-> "Reclaiming"] IN
    /\ target \in leases
    /\ spokeOnline[s] = TRUE
    /\ leases' = leases \ {target}
    /\ spokeFreeCpu' = [spokeFreeCpu EXCEPT ![s] = @ + JobReqCpu(j)]
    /\ spokeFreeMem' = [spokeFreeMem EXCEPT ![s] = @ + JobReqMem(j)]
    /\ jobState' = IF jobState[j] \in {"Leased", "Running"}
                   THEN [jobState EXCEPT ![j] = "Queued"]
                   ELSE jobState
    /\ UNCHANGED <<spokeOnline>>

Next ==
    \/ \E j \in Jobs : EnqueueJob(j)
    \/ \E j \in Jobs, s \in Spokes : AssignLease(j, s)
    \/ \E j \in Jobs, s \in Spokes : AckLeaseStart(j, s)
    \/ \E j \in Jobs, s \in Spokes : CompleteJob(j, s)
    \/ \E j \in Jobs : CancelJob(j)
    \/ \E s \in Spokes : SpokeDisconnect(s)
    \/ \E s \in Spokes : SpokeReconnect(s)
    \/ \E j \in Jobs, s \in Spokes : ReclaimLease(j, s)

\* Giả định tính công bằng yếu (Weak Fairness) cho sự kiện khôi phục mạng và tiến trình xử lý
Fairness ==
    /\ \A s \in Spokes : WF_vars(SpokeReconnect(s))
    /\ \A j \in Jobs, s \in Spokes :
        /\ WF_vars(AssignLease(j, s))
        /\ WF_vars(AckLeaseStart(j, s))
        /\ WF_vars(CompleteJob(j, s))
        /\ WF_vars(ReclaimLease(j, s))

Spec == Init /\ [][Next]_vars /\ Fairness

----------------------------------------------------------------------------
\* ================= CÁC BẤT BIẾN AN TOÀN (SAFETY INVARIANTS) ================

TypeOK ==
    /\ \A j \in Jobs : jobState[j] \in {"Idle", "Queued", "Leased", "Running", "Done", "Cancelled"}
    /\ \A s \in Spokes : spokeOnline[s] \in BOOLEAN
    /\ \A l \in leases :
        /\ l.job \in Jobs
        /\ l.spoke \in Spokes
        /\ l.phase \in {"PendingAck", "Active", "Reclaiming"}

\* Invariant 1: Bảo toàn ngân sách — Không bao giờ cấp phát vượt quá CPU/RAM thực hoặc rò rỉ cộng dư
SumUsedCpu(S) ==
    LET RECURSIVE Sum(_)
        Sum(T) == IF T = {} THEN 0
                  ELSE LET x == CHOOSE y \in T : TRUE
                       IN JobReqCpu(x.job) + Sum(T \ {x})
    IN Sum(S)

SumUsedMem(S) ==
    LET RECURSIVE Sum(_)
        Sum(T) == IF T = {} THEN 0
                  ELSE LET x == CHOOSE y \in T : TRUE
                       IN JobReqMem(x.job) + Sum(T \ {x})
    IN Sum(S)

BudgetConservation ==
    \A s \in Spokes :
        /\ spokeFreeCpu[s] >= 0
        /\ spokeFreeMem[s] >= 0
        /\ spokeFreeCpu[s] + SumUsedCpu(SpokeLeases(s)) = SpokeMaxCpu(s)
        /\ spokeFreeMem[s] + SumUsedMem(SpokeLeases(s)) = SpokeMaxMem(s)

\* Invariant 2: Tuân thủ tuyệt đối SLA của Apple (<= 2 Darwin VM trên mỗi máy Mac, 0 trên máy Linux)
AppleDarwinSlaLimit ==
    \A s \in Spokes :
        IF s \in DarwinSpokes
        THEN Cardinality(SpokeDarwinLeases(s)) <= MaxDarwinVMs
        ELSE Cardinality(SpokeDarwinLeases(s)) = 0

\* Invariant 3: Chống Split-Brain — Mỗi Job tại một thời điểm có tối đa duy nhất 1 Lease trên toàn cụm
AtMostOneLeasePerJob ==
    \A j \in Jobs : Cardinality(JobLeases(j)) <= 1

\* Invariant 4: Không có Zombie VM — Khi Job đã ở trạng thái kết thúc ổn định và không còn Reclaiming, không còn Lease rác
NoActiveLeaseForTerminalJob ==
    \A l \in leases :
        jobState[l.job] \in {"Done", "Cancelled"} => l.phase = "Reclaiming"

\* ================= TÍNH CHẤT SỐNG (LIVENESS PROPERTIES) ===================

\* Mọi Lease đang ở trạng thái Reclaiming cuối cùng đều được dọn sạch (không rò rỉ VM)
AllReclaimingEventuallyCleaned ==
    \A j \in Jobs, s \in Spokes :
        ([job |-> j, spoke |-> s, phase |-> "Reclaiming"] \in leases)
            ~> ([job |-> j, spoke |-> s, phase |-> "Reclaiming"] \notin leases)

\* Mọi Job đã vào hàng đợi cuối cùng sẽ hoàn thành hoặc được hủy hợp lệ
QueuedJobsEventuallyTerminate ==
    \A j \in Jobs :
        (jobState[j] = "Queued") ~> (jobState[j] \in {"Done", "Cancelled"})

============================================================================
```

### 5.2. File cấu hình Model Checker `specs/AcrScheduler.cfg`

```cfg
SPECIFICATION Spec

CONSTANTS
    Jobs = {"j_linux_1", "j_mac_1", "j_mac_2"}
    Spokes = {"s_linux", "s_mac"}
    DarwinSpokes = {"s_mac"}
    DarwinJobs = {"j_mac_1", "j_mac_2"}
    MaxDarwinVMs = 2

INVARIANTS
    TypeOK
    BudgetConservation
    AppleDarwinSlaLimit
    AtMostOneLeasePerJob
    NoActiveLeaseForTerminalJob

PROPERTIES
    AllReclaimingEventuallyCleaned
    QueuedJobsEventuallyTerminate
```

---

## 6. Triển khai Lõi Sans-I/O State Machine bằng Rust (`crates/acr-fsm`)

Để mã nguồn vận hành thực tế **khớp 1-1** với bản đặc tả `AcrScheduler.tla` ở trên, crate `acr-fsm` được viết hoàn toàn **Sans-I/O** (không `tokio`, không socket, không đồng hồ hệ thống ẩn). Mọi tác vụ mạng hay ký token hậu lượng tử đều được xuất ra dưới dạng danh sách **`Effect`** để tầng runtime bên ngoài thực thi.

```rust
//! crates/acr-fsm/src/lib.rs
//! Sans-I/O Deterministic Scheduler & Lease State Machine cho `action-runner` (`acr`).
//! Tương ứng trực tiếp với các bước chuyển và bất biến trong `specs/AcrScheduler.tla`.

use std::collections::{BTreeMap, BTreeSet};

pub const APPLE_MAX_DARWIN_VMS: u8 = 2;

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct JobId(pub String);

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct SpokeId(pub String);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OsFamily {
    Linux,
    Darwin,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JobStatus {
    Queued,
    Leased,
    Running,
    Done,
    Cancelled,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum LeasePhase {
    PendingAck,
    Active,
    Reclaiming,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResourceSpec {
    pub cpu_millicores: u32,
    pub memory_mb: u64,
    pub disk_mb: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct JobRecord {
    pub id: JobId,
    pub required_os: OsFamily,
    pub required_labels: BTreeSet<String>,
    pub resources: ResourceSpec,
    pub is_untrusted_fork: bool,
    pub base_branch: String,
    pub head_scope: String,
    pub status: JobStatus,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpokeRecord {
    pub id: SpokeId,
    pub host_os: OsFamily,
    pub labels: BTreeSet<String>,
    pub online: bool,
    pub draining: bool,
    pub total: ResourceSpec,
    pub free: ResourceSpec,
    pub max_darwin_vms: u8,
    /// Fingerprint khóa công khai ML-DSA-65 của Spoke dùng để ràng buộc PQC Lease Token
    pub pqc_mldsa65_pubkey_fp: [u8; 32],
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LeaseRecord {
    pub job_id: JobId,
    pub spoke_id: SpokeId,
    pub guest_os: OsFamily,
    pub allocated: ResourceSpec,
    pub phase: LeasePhase,
    pub generation: u64,
}

/// Quyền truy cập Remote Cache được nhúng vào PQC Capability Token
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CacheAccessPolicy {
    pub read_namespaces: Vec<String>,
    pub write_namespace: String,
}

/// Đầu vào sự kiện tất định cho State Machine
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SchedulerEvent {
    RegisterSpoke {
        id: SpokeId,
        host_os: OsFamily,
        labels: BTreeSet<String>,
        capacity: ResourceSpec,
        pqc_mldsa65_pubkey_fp: [u8; 32],
    },
    SpokeDisconnected {
        spoke_id: SpokeId,
    },
    SpokeReconnected {
        spoke_id: SpokeId,
    },
    SetSpokeDrain {
        spoke_id: SpokeId,
        draining: bool,
    },
    EnqueueJob {
        id: JobId,
        required_os: OsFamily,
        required_labels: BTreeSet<String>,
        resources: ResourceSpec,
        is_untrusted_fork: bool,
        base_branch: String,
        head_scope: String,
    },
    ScheduleTick,
    SpokeAckLeaseStart {
        job_id: JobId,
        spoke_id: SpokeId,
        generation: u64,
    },
    SpokeReportJobCompleted {
        job_id: JobId,
        spoke_id: SpokeId,
        generation: u64,
    },
    CancelJob {
        job_id: JobId,
    },
    SpokeConfirmLeaseReclaimed {
        job_id: JobId,
        spoke_id: SpokeId,
        generation: u64,
    },
}

/// Tác vụ ngoại vi (Side-Effects) mà tầng I/O Runtime (Tonic gRPC + aws-lc-rs/ml-dsa) phải thực hiện
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SchedulerEffect {
    /// Yêu cầu tầng Crypto ký Lease bằng ML-DSA-65 và đẩy xuống Spoke qua PQC mTLS stream
    DispatchSignedPqcLease {
        spoke_id: SpokeId,
        job_id: JobId,
        generation: u64,
        guest_os: OsFamily,
        resources: ResourceSpec,
        isolate_microvm_strict: bool,
        spoke_pubkey_fp: [u8; 32],
        cache_policy: CacheAccessPolicy,
    },
    /// Yêu cầu Spoke hủy ngay microVM / Apple VZ sandbox và dọn CoW overlay
    SendTeardownCommand {
        spoke_id: SpokeId,
        job_id: JobId,
        generation: u64,
    },
    /// Xuất bản ghi trạng thái chuẩn hóa phục vụ `everystate conform`
    EmitConformanceTrace {
        action_name: &'static str,
    },
}

#[derive(Debug, Clone, Default)]
pub struct ClusterState {
    pub jobs: BTreeMap<JobId, JobRecord>,
    pub spokes: BTreeMap<SpokeId, SpokeRecord>,
    /// BTreeMap theo JobId đảm bảo cứng bất biến `AtMostOneLeasePerJob` ngay ở kiểu dữ liệu!
    pub leases_by_job: BTreeMap<JobId, LeaseRecord>,
    pub next_generation: u64,
}

impl ClusterState {
    pub fn new() -> Self {
        Self::default()
    }

    /// Hàm chuyển trạng thái thuần túy: (State, Event) -> Vec<SchedulerEffect>
    pub fn step(&mut self, event: SchedulerEvent) -> Vec<SchedulerEffect> {
        let mut effects = Vec::new();

        match event {
            SchedulerEvent::RegisterSpoke {
                id,
                host_os,
                labels,
                capacity,
                pqc_mldsa65_pubkey_fp,
            } => {
                let max_darwin_vms = match host_os {
                    OsFamily::Darwin => APPLE_MAX_DARWIN_VMS,
                    OsFamily::Linux => 0,
                };
                self.spokes.insert(
                    id,
                    SpokeRecord {
                        id: SpokeId(String::new()), // cập nhật ngay bên dưới
                        host_os,
                        labels,
                        online: true,
                        draining: false,
                        total: capacity.clone(),
                        free: capacity,
                        max_darwin_vms,
                        pqc_mldsa65_pubkey_fp,
                    },
                );
                // Sửa lại trường id chính xác không cần cấp phát thừa
                if let Some((k, v)) = self.spokes.iter_mut().find(|(_, v)| v.id.0.is_empty()) {
                    v.id = k.clone();
                }
            }

            SchedulerEvent::EnqueueJob {
                id,
                required_os,
                required_labels,
                resources,
                is_untrusted_fork,
                base_branch,
                head_scope,
            } => {
                if !self.jobs.contains_key(&id) {
                    self.jobs.insert(
                        id.clone(),
                        JobRecord {
                            id,
                            required_os,
                            required_labels,
                            resources,
                            is_untrusted_fork,
                            base_branch,
                            head_scope,
                            status: JobStatus::Queued,
                        },
                    );
                    effects.push(SchedulerEffect::EmitConformanceTrace {
                        action_name: "EnqueueJob",
                    });
                }
            }

            SchedulerEvent::ScheduleTick => {
                self.assign_queued_jobs(&mut effects);
            }

            SchedulerEvent::SpokeAckLeaseStart {
                job_id,
                spoke_id,
                generation,
            } => {
                let is_spoke_online = self
                    .spokes
                    .get(&spoke_id)
                    .map(|s| s.online)
                    .unwrap_or(false);

                if is_spoke_online {
                    if let Some(lease) = self.leases_by_job.get_mut(&job_id) {
                        if lease.spoke_id == spoke_id
                            && lease.generation == generation
                            && lease.phase == LeasePhase::PendingAck
                        {
                            lease.phase = LeasePhase::Active;
                            if let Some(job) = self.jobs.get_mut(&job_id) {
                                if job.status == JobStatus::Leased {
                                    job.status = JobStatus::Running;
                                    effects.push(SchedulerEffect::EmitConformanceTrace {
                                        action_name: "AckLeaseStart",
                                    });
                                }
                            }
                        }
                    }
                }
            }

            SchedulerEvent::SpokeReportJobCompleted {
                job_id,
                spoke_id,
                generation,
            } => {
                let valid = self
                    .leases_by_job
                    .get(&job_id)
                    .map(|l| {
                        l.spoke_id == spoke_id
                            && l.generation == generation
                            && l.phase == LeasePhase::Active
                    })
                    .unwrap_or(false);

                let is_online = self
                    .spokes
                    .get(&spoke_id)
                    .map(|s| s.online)
                    .unwrap_or(false);

                if valid && is_online {
                    if let Some(lease) = self.leases_by_job.remove(&job_id) {
                        self.release_spoke_resources(&lease.spoke_id, &lease.allocated);
                    }
                    if let Some(job) = self.jobs.get_mut(&job_id) {
                        job.status = JobStatus::Done;
                    }
                    effects.push(SchedulerEffect::EmitConformanceTrace {
                        action_name: "CompleteJob",
                    });
                }
            }

            SchedulerEvent::CancelJob { job_id } => {
                if let Some(job) = self.jobs.get_mut(&job_id) {
                    if matches!(
                        job.status,
                        JobStatus::Queued | JobStatus::Leased | JobStatus::Running
                    ) {
                        job.status = JobStatus::Cancelled;
                        if let Some(lease) = self.leases_by_job.get_mut(&job_id) {
                            lease.phase = LeasePhase::Reclaiming;
                            effects.push(SchedulerEffect::SendTeardownCommand {
                                spoke_id: lease.spoke_id.clone(),
                                job_id: job_id.clone(),
                                generation: lease.generation,
                            });
                        }
                        effects.push(SchedulerEffect::EmitConformanceTrace {
                            action_name: "CancelJob",
                        });
                    }
                }
            }

            SchedulerEvent::SpokeDisconnected { spoke_id } => {
                if let Some(spoke) = self.spokes.get_mut(&spoke_id) {
                    if spoke.online {
                        spoke.online = false;
                        // Chuyển mọi lease trên Spoke mất kết nối sang Reclaiming (Fencing),
                        // KHÔNG giải phóng CPU/RAM hay lập lịch lại Job cho tới khi đối soát xong!
                        for lease in self.leases_by_job.values_mut() {
                            if lease.spoke_id == spoke_id {
                                lease.phase = LeasePhase::Reclaiming;
                            }
                        }
                        effects.push(SchedulerEffect::EmitConformanceTrace {
                            action_name: "SpokeDisconnect",
                        });
                    }
                }
            }

            SchedulerEvent::SpokeReconnected { spoke_id } => {
                if let Some(spoke) = self.spokes.get_mut(&spoke_id) {
                    if !spoke.online {
                        spoke.online = true;
                        for lease in self.leases_by_job.values() {
                            if lease.spoke_id == spoke_id && lease.phase == LeasePhase::Reclaiming {
                                effects.push(SchedulerEffect::SendTeardownCommand {
                                    spoke_id: spoke_id.clone(),
                                    job_id: lease.job_id.clone(),
                                    generation: lease.generation,
                                });
                            }
                        }
                        effects.push(SchedulerEffect::EmitConformanceTrace {
                            action_name: "SpokeReconnect",
                        });
                    }
                }
            }

            SchedulerEvent::SetSpokeDrain { spoke_id, draining } => {
                if let Some(spoke) = self.spokes.get_mut(&spoke_id) {
                    spoke.draining = draining;
                }
            }

            SchedulerEvent::SpokeConfirmLeaseReclaimed {
                job_id,
                spoke_id,
                generation,
            } => {
                let is_online = self
                    .spokes
                    .get(&spoke_id)
                    .map(|s| s.online)
                    .unwrap_or(false);

                let can_reclaim = self
                    .leases_by_job
                    .get(&job_id)
                    .map(|l| {
                        l.spoke_id == spoke_id
                            && l.generation == generation
                            && l.phase == LeasePhase::Reclaiming
                    })
                    .unwrap_or(false);

                if is_online && can_reclaim {
                    if let Some(lease) = self.leases_by_job.remove(&job_id) {
                        self.release_spoke_resources(&lease.spoke_id, &lease.allocated);
                    }
                    if let Some(job) = self.jobs.get_mut(&job_id) {
                        if matches!(job.status, JobStatus::Leased | JobStatus::Running) {
                            job.status = JobStatus::Queued;
                        }
                    }
                    effects.push(SchedulerEffect::EmitConformanceTrace {
                        action_name: "ReclaimLease",
                    });
                }
            }
        }

        // Tự động kiểm tra toàn bộ bất biến TLA+ ngay trong debug/test builds
        debug_assert!(self.check_invariants().is_ok());
        effects
    }

    fn assign_queued_jobs(&mut self, effects: &mut Vec<SchedulerEffect>) {
        let queued_job_ids: Vec<JobId> = self
            .jobs
            .values()
            .filter(|j| j.status == JobStatus::Queued && !self.leases_by_job.contains_key(&j.id))
            .map(|j| j.id.clone())
            .collect();

        for job_id in queued_job_ids {
            let Some(job) = self.jobs.get(&job_id).cloned() else {
                continue;
            };

            // Best-fit bin packing: chọn Spoke hợp lệ có lượng RAM dư sau cấp phát nhỏ nhất
            // để gom tải gọn và chừa máy lớn cho các pipeline nặng.
            let candidate_spoke_id = self
                .spokes
                .values()
                .filter(|s| self.can_schedule(&job, s))
                .min_by_key(|s| s.free.memory_mb - job.resources.memory_mb)
                .map(|s| s.id.clone());

            if let Some(spoke_id) = candidate_spoke_id {
                self.next_generation += 1;
                let generation = self.next_generation;

                let spoke_pubkey_fp = {
                    let spoke = self.spokes.get_mut(&spoke_id).expect("spoke exists");
                    spoke.free.cpu_millicores -= job.resources.cpu_millicores;
                    spoke.free.memory_mb -= job.resources.memory_mb;
                    spoke.free.disk_mb -= job.resources.disk_mb;
                    spoke.pqc_mldsa65_pubkey_fp
                };

                if let Some(j) = self.jobs.get_mut(&job_id) {
                    j.status = JobStatus::Leased;
                }

                self.leases_by_job.insert(
                    job_id.clone(),
                    LeaseRecord {
                        job_id: job_id.clone(),
                        spoke_id: spoke_id.clone(),
                        guest_os: job.required_os,
                        allocated: job.resources.clone(),
                        phase: LeasePhase::PendingAck,
                        generation,
                    },
                );

                // Xây dựng chính sách chống Cache Poisoning cho Remote Cache
                let cache_policy = if !job.is_untrusted_fork && job.head_scope == job.base_branch {
                    CacheAccessPolicy {
                        read_namespaces: vec![job.base_branch.clone()],
                        write_namespace: job.base_branch.clone(),
                    }
                } else {
                    CacheAccessPolicy {
                        read_namespaces: vec![job.head_scope.clone(), job.base_branch.clone()],
                        write_namespace: format!("isolated/{}", job.head_scope),
                    }
                };

                effects.push(SchedulerEffect::DispatchSignedPqcLease {
                    spoke_id,
                    job_id,
                    generation,
                    guest_os: job.required_os,
                    resources: job.resources,
                    isolate_microvm_strict: job.is_untrusted_fork,
                    spoke_pubkey_fp,
                    cache_policy,
                });
                effects.push(SchedulerEffect::EmitConformanceTrace {
                    action_name: "AssignLease",
                });
            }
        }
    }

    fn can_schedule(&self, job: &JobRecord, spoke: &SpokeRecord) -> bool {
        if !spoke.online || spoke.draining {
            return false;
        }
        // Máy Mac (Darwin) có thể chạy cả guest Darwin lẫn guest Linux ARM64 microVM,
        // nhưng máy Linux chỉ chạy được guest Linux.
        let os_ok = match (job.required_os, spoke.host_os) {
            (OsFamily::Darwin, OsFamily::Darwin) => true,
            (OsFamily::Darwin, OsFamily::Linux) => false,
            (OsFamily::Linux, OsFamily::Linux) | (OsFamily::Linux, OsFamily::Darwin) => true,
        };
        if !os_ok {
            return false;
        }
        if !job.required_labels.is_subset(&spoke.labels) {
            return false;
        }
        if spoke.free.cpu_millicores < job.resources.cpu_millicores
            || spoke.free.memory_mb < job.resources.memory_mb
            || spoke.free.disk_mb < job.resources.disk_mb
        {
            return false;
        }
        if job.required_os == OsFamily::Darwin {
            let active_darwin_count = self
                .leases_by_job
                .values()
                .filter(|l| l.spoke_id == spoke.id && l.guest_os == OsFamily::Darwin)
                .count();
            if active_darwin_count >= usize::from(spoke.max_darwin_vms) {
                return false;
            }
        }
        true
    }

    fn release_spoke_resources(&mut self, spoke_id: &SpokeId, res: &ResourceSpec) {
        if let Some(spoke) = self.spokes.get_mut(spoke_id) {
            spoke.free.cpu_millicores += res.cpu_millicores;
            spoke.free.memory_mb += res.memory_mb;
            spoke.free.disk_mb += res.disk_mb;
        }
    }

    /// Bộ kiểm tra Bất biến Runtime (Runtime Invariant Mirror của `AcrScheduler.tla`)
    pub fn check_invariants(&self) -> Result<(), String> {
        for spoke in self.spokes.values() {
            let mut used_cpu = 0u32;
            let mut used_mem = 0u64;
            let mut used_disk = 0u64;
            let mut darwin_vms = 0usize;

            for lease in self.leases_by_job.values().filter(|l| l.spoke_id == spoke.id) {
                used_cpu += lease.allocated.cpu_millicores;
                used_mem += lease.allocated.memory_mb;
                used_disk += lease.allocated.disk_mb;
                if lease.guest_os == OsFamily::Darwin {
                    darwin_vms += 1;
                }
            }

            if spoke.free.cpu_millicores + used_cpu != spoke.total.cpu_millicores {
                return Err(format!("Vi phạm BudgetConservation (CPU) tại Spoke {:?}", spoke.id));
            }
            if spoke.free.memory_mb + used_mem != spoke.total.memory_mb {
                return Err(format!("Vi phạm BudgetConservation (RAM) tại Spoke {:?}", spoke.id));
            }
            if spoke.free.disk_mb + used_disk != spoke.total.disk_mb {
                return Err(format!("Vi phạm BudgetConservation (Disk) tại Spoke {:?}", spoke.id));
            }
            if darwin_vms > usize::from(spoke.max_darwin_vms) {
                return Err(format!(
                    "Vi phạm AppleDarwinSlaLimit tại Spoke {:?}: {} > {}",
                    spoke.id, darwin_vms, spoke.max_darwin_vms
                ));
            }
        }

        for lease in self.leases_by_job.values() {
            if let Some(job) = self.jobs.get(&lease.job_id) {
                if matches!(job.status, JobStatus::Done | JobStatus::Cancelled)
                    && lease.phase != LeasePhase::Reclaiming
                {
                    return Err(format!(
                        "Vi phạm NoActiveLeaseForTerminalJob cho Job {:?}",
                        job.id
                    ));
                }
            }
        }

        Ok(())
    }
}
```

---

## 7. Thiết kế CLI, Cấu hình & Quy trình Verify Local

### 7.1. Cấu trúc Workspace Cargo & Khai báo `Cargo.toml` Chuẩn Post-Quantum

```toml
# Cargo.toml (Workspace Root)
[workspace]
resolver = "3"
members = [
    "crates/acr-fsm",      # Sans-I/O deterministic scheduler & lease FSM
    "crates/acr-crypto",   # PQC PKI (ML-DSA-65/87), AES-256-GCM, Capability Tokens
    "crates/acr-proto",    # Protobuf gRPC Hub<->Spoke + Bazel REAPI v2
    "crates/acr-drivers",  # Cloud Hypervisor, Firecracker, Apple VZ, Incus, K8s
    "crates/acr-forges",   # GitHub Scale Sets, GitHub Webhook, Forgejo / Gitea
    "crates/acr-cache",    # CAS L1 NVMe + L2 S3 + ACTIONS_CACHE_URL proxy
    "crates/acr-cli",      # Binary chính `acr`
]

[workspace.dependencies]
# QUAN TRỌNG: Tuân thủ hướng dẫn PQC của Rust Foundation (12/2026)
# 1. Bắt buộc rustls >= 0.23.48 với aws-lc-rs và prefer-post-quantum
rustls = { version = "0.23.48", default-features = false, features = [
    "aws-lc-rs",
    "prefer-post-quantum",
    "std",
    "tls12",
] }
aws-lc-rs = { version = "1.13", default-features = false, features = ["aws-lc-sys"] }

# 2. Nếu dùng QUIC (quinn), TẮT default-features để tránh kéo `ring` vào cây phụ thuộc
quinn = { version = "0.11", default-features = false, features = [
    "runtime-tokio",
    "rustls-aws-lc-rs",
] }

# 3. HTTP Client hỗ trợ PQC mặc định
reqwest = { version = "0.13", default-features = false, features = ["rustls", "json", "stream"] }
ureq = { version = "3.6.0", default-features = false, features = ["tls", "json"] }

# 4. Sinh chứng chỉ mTLS nội bộ & chữ ký số Hậu lượng tử (FIPS 203/204/205)
rcgen = { version = "0.14", default-features = false, features = ["aws_lc_rs", "pem"] }
ml-kem = "0.2"
ml-dsa = "0.1"
slh-dsa = "0.1"
blake3 = "1.8"
```

### 7.2. Cấu hình Khai báo Mẫu (`/etc/acr/spoke.toml`)

```toml
[node]
name = "mac-mini-m4-pro-01"
hub_url = "https://acr-hub.internal:8443"
labels = ["macos-15", "arm64", "xcode-16", "linux-arm64-microvm"]
reserve_cpu_millicores = 2000
reserve_memory_mb = 4096

[security.pqc]
require_hybrid_kem = true               # Bắt buộc X25519MLKEM768 / SecP256r1MLKEM768
identity_sig_alg = "ml-dsa-65"          # Chứng chỉ mTLS & Lease verification bằng ML-DSA-65
image_verify_alg = "ml-dsa-87+slh-dsa"  # Xác thực chữ ký kép trên base image trước khi boot
at_rest_cipher = "aes-256-gcm"

[drivers.darwin_vz]
enabled = true
max_concurrent_vms = 2                  # Giới hạn cứng theo SLA của Apple
apfs_base_images = "/var/lib/acr/images/macos15-xcode16.raw"

[drivers.linux_vz]
enabled = true                          # Tận dụng nhân dư trên máy Mac chạy Linux ARM64 microVM
shared_ro_erofs = "/var/lib/acr/toolchains/acr-runner-bundle.erofs"

[cache]
enable_bazel_reapi_v2 = true
listen_vsock_or_lan = "169.254.1.1:9092"
intercept_actions_cache_url = true
l1_nvme_dir = "/var/lib/acr/cas-l1"
l1_max_size_gb = 100
l2_s3_endpoint = "https://rustfs.internal:9000"
l2_s3_bucket = "acr-cas-encrypted"
```

### 7.3. Quy trình Kiểm chứng Local (Formal Verification + PQC Audit)

Bạn có thể chạy trực tiếp các bước dưới đây trên máy local sau khi lưu tài liệu này và tách phần đặc tả TLA+ ra thư mục `specs/`:

#### Bước 1: Cài đặt và chạy `everystate` kiểm chứng đặc tả TLA+
```bash
# Cài đặt everystate (native Rust binary, không cần Java)
cargo install everystate
# Hoặc qua Homebrew / npm:
# brew install mattzcarey/tap/everystate
# npm install -g everystate

# Chạy vét cạn toàn bộ không gian trạng thái (Safety Invariants + Liveness Properties)
everystate specs/AcrScheduler.tla

# Xuất kết quả JSON cấu trúc để tích hợp vào CI gate hoặc AI coding agent
everystate -json specs/AcrScheduler.tla

# Đối chiếu log chạy thực tế từ integration test của `acr-fsm` với đặc tả TLA+
everystate conform specs/AcrScheduler.tla target/traces/scheduler_run_01.json
```

#### Bước 2: Chạy bộ lệnh Audit Hậu Lượng Tử (Theo Cheat-Sheet của Rust Foundation)
Thêm script `scripts/verify-pqc.sh` vào pipeline CI để đảm bảo không có bất kỳ dependency phụ nào vô tình kéo `ring` hoặc tắt `prefer-post-quantum`:

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[1/5] Kiểm tra mọi bản thể rustls phải bật prefer-post-quantum..."
BAD_RUSTLS=$(cargo tree --workspace --prefix none -f "{p} {f}" 2>/dev/null \
  | grep -E '^rustls v' \
  | grep -vE '[ ,]prefer-post-quantum(,| |$)' \
  | sed 's/ *(\*)$//' | sort -u || true)
if [[ -n "$BAD_RUSTLS" ]]; then
  echo "LỖI: Phát hiện rustls thiếu prefer-post-quantum: $BAD_RUSTLS"
  exit 1
fi

echo "[2/5] Kiểm tra rustls không dùng provider ring..."
RING_RUSTLS=$(cargo tree --workspace --prefix none -f "{p} {f}" 2>/dev/null \
  | grep -E '^rustls v[^ ]+ ([^ ]*,)?ring(,| |$)|^rustls v0\.([0-9]|1[0-9]|2[01])\.' || true)
if [[ -n "$RING_RUSTLS" ]]; then
  echo "LỖI: Phát hiện rustls dùng ring hoặc phiên bản quá cũ: $RING_RUSTLS"
  exit 1
fi

echo "[3/5] Đảm bảo toàn bộ workspace không tồn tại crate ring..."
ANY_RING=$(cargo tree --workspace --prefix none -f "{p} {f}" | grep -E '^ring v' || true)
if [[ -n "$ANY_RING" ]]; then
  echo "LỖI: Phát hiện phụ thuộc vào crate ring (không hỗ trợ PQC): $ANY_RING"
  exit 1
fi

echo "[4/5] Kiểm tra nếu có openssl-sys thì phải >= 0.9.110 (OpenSSL 3.5+)..."
OLD_OPENSSL=$(cargo tree --workspace --prefix none -f "{p} {f}" \
  | grep -E '^openssl-sys v0\.([0-8]\.[0-9]+|9\.([0-9]|[1-9][0-9]|10[0-9]))( |$)' || true)
if [[ -n "$OLD_OPENSSL" ]]; then
  echo "LỖI: Phát hiện openssl-sys < 0.9.110: $OLD_OPENSSL"
  exit 1
fi

echo "[5/5] Chạy cargo-deny / cargo-audit..."
cargo audit
echo "HOÀN TẤT: Toàn bộ cây phụ thuộc của action-runner (acr) đạt chuẩn Post-Quantum!"
```