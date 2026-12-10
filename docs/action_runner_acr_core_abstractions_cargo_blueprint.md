# Action-Runner (`acr`) — Thiết Kế Trừu Tượng Hóa Cốt Lõi (Core Abstractions) & Bộ Khung Cargo Workspace Thực Thi

> **Vai trò tài liệu:** Bản thiết kế chi tiết mức mã nguồn (Low-Level & High-Level Software Design) bổ trợ cho tài liệu Kiến trúc & Đặc tả Hình thức.
>
> **Mục tiêu:** Giúp kỹ sư nắm trọn bức tranh luồng dữ liệu, ranh giới giữa các crate, các Trait trừu tượng hóa cốt lõi (`ForgeAdapter`, `SandboxDriver`, `CasBackend`, `PqcSigner`), cách vận hành vòng lặp **Sans-I/O Reactor**, và cung cấp sẵn mã nguồn khung để khởi tạo dự án Cargo chạy kiểm chứng với `everystate conform`.

---

## Mục Lục

1. [Kiến trúc Phân lớp & Ranh giới Trách nhiệm (Layered Architecture)](#1-kiến-trúc-phân-lớp--ranh-giới-trách-nhiệm-layered-architecture)
2. [Đồ thị Phụ thuộc Cargo Workspace & Luồng Dữ liệu End-to-End](#2-đồ-thị-phụ-thuộc-cargo-workspace--luồng-dữ-liệu-end-to-end)
3. [High-Level Abstractions: Các Trait Cốt lõi của Hệ thống](#3-high-level-abstractions-các-trait-cốt-lõi-của-hệ-thống)
4. [Thiết kế Vòng lặp Điều phối Sans-I/O Reactor (`HubReactor` & `SpokeAgent`)](#4-thiết-kế-vòng-lặp-điều-phối-sans-io-reactor-hubreactor--spokeagent)
5. [Triển khai `acr-crypto`: PQC mTLS (`rustls` + `aws-lc-rs`) & ML-DSA-65 Lease Token](#5-triển-khai-acr-crypto-pqc-mtls-rustls--aws-lc-rs--ml-dsa-65-lease-token)
6. [Triển khai `acr-fsm` Conformance Harness: Kết nối `proptest` với `everystate conform`](#6-triển-khai-acr-fsm-conformance-harness-kết-nối-proptest-với-everystate-conform)
7. [Hướng dẫn Khởi tạo Nhanh & Kiểm thử tại Local](#7-hướng-dẫn-khởi-tạo-nhanh--kiểm-thử-tại-local)

---

## 1. Kiến trúc Phân lớp & Ranh giới Trách nhiệm (Layered Architecture)

Để đảm bảo tiến trình `acr` đạt hiệu năng tối đa (tiêu thụ $< 20\text{ MB}$ RAM nền trên Spoke, xử lý hàng nghìn sự kiện lập lịch/giây trên Hub) mà vẫn **chứng minh được tính đúng đắn bằng toán học** qua `everystate`, toàn bộ mã nguồn tuân thủ kiến trúc **Functional Core, Imperative Shell (Lõi Thuần Khiết, Vỏ Thực Thi)**:

```text
+-----------------------------------------------------------------------------------+
|                        LỚP 4: CLI & RUNTIME SHELL (acr-cli)                       |
|     Quản lý cấu hình nóng (TOML), Signals, Metrics (OpenTelemetry), CLI UX        |
+-----------------------------------------+-----------------------------------------+
                                          |
          +-------------------------------+-------------------------------+
          | (Chế độ `acr hub`)                                            | (Chế độ `acr spoke`)
          v                                                               v
+-----------------------------------------+     +-----------------------------------+
|      LỚP 3A: HUB IMPERATIVE SHELL       |     |    LỚP 3B: SPOKE IMPERATIVE SHELL |
| - Forge Pollers / Webhook Listeners     |     | - Outbound PQC mTLS Stream Client |
| - PQC mTLS gRPC/QUIC Hub Server         |     | - Host Telemetry Collector (PSI)  |
| - WAL / SQLite State Snapshotter        |     | - Local `acr-cache` Proxy & REAPI |
+--------------------+--------------------+     +-----------------+-----------------+
                     |                                            |
                     | (SchedulerEvent)                           | (SandboxCommand)
                     v                                            v
+-----------------------------------------+     +-----------------------------------+
|   LỚP 1: DETERMINISTIC CORE (acr-fsm)   |     |  LỚP 2B: SANDBOX DRIVERS          |
| - 100% Sans-I/O, Zero Async, Zero Lock  |     | - CloudHypervisor / Firecracker   |
| - Bin-packing, Apple SLA, Lease Fencing |     | - Apple Virtualization.framework  |
| - Đối xứng 1-1 với `AcrScheduler.tla`   |     | - Incus Unix Socket / K8s kube-rs |
+--------------------+--------------------+     +-----------------+-----------------+
                     |                                            |
                     +---------------------+----------------------+
                                           |
                                           v
+-----------------------------------------------------------------------------------+
|               LỚP 2A: NỀN TẢNG MẬT MÃ HẬU LƯỢNG TỬ & GIAO THỨC                    |
| - `acr-crypto`: ML-KEM TLS Config, ML-DSA-65 Token, SLH-DSA Image Verify, AES-256 |
| - `acr-proto` : Định nghĩa gRPC Hub<->Spoke & Bazel Remote Execution API v2       |
+-----------------------------------------------------------------------------------+
```

### Ba nguyên tắc bất di bất dịch trong kiến trúc của `acr`:

1. **`acr-fsm` không biết mạng và thời gian là gì:** Mọi quyết định cấp phát CPU/RAM, khóa giới hạn $2$ VM macOS, thu hồi Zombie VM khi rớt mạng hay phân quyền chống đầu độc cache đều nằm gọn trong `acr-fsm`. Nếu cần thời gian (ví dụ tính timeout), vỏ ngoài truyền `LogicalTick(u64)` vào qua `SchedulerEvent`.
2. **Mọi ranh giới I/O đều đi qua Trait tĩnh hoặc Enum đóng:** Không dùng dynamic plugin qua tiến trình phụ tốn kém IPC như GARM trừ khi người dùng chủ động cấu hình custom external driver. Các driver cốt lõi được biên dịch tĩnh (compile-time feature flags theo target OS: `#[cfg(target_os = "macos")]` cho Apple VZ, `#[cfg(target_os = "linux")]` cho KVM/Firecracker/Incus).
3. **Zero-Trust bằng Capability Token Hậu Lượng Tử:** Spoke không bao giờ nhận trực tiếp Personal Access Token (PAT) hay GitHub App Private Key của tổ chức. Hub chỉ đổi lấy một **Ephemeral JIT Runner Config** dùng một lần duy nhất cho đúng `job_id` đó, bọc trong một **PQC Lease Token ký bằng ML-DSA-65** có ràng buộc cứng với khóa công khai của đúng Spoke được chỉ định.

---

## 2. Đồ thị Phụ thuộc Cargo Workspace & Luồng Dữ liệu End-to-End

### 2.1. Sơ đồ Phụ thuộc giữa các Crates (DAG)

Đồ thị phụ thuộc được thiết kế một chiều chặt chẽ để thời gian biên dịch nhanh và không bao giờ xảy ra vòng lặp phụ thuộc:

* `acr-fsm`: **0 external I/O dependencies** (chỉ dùng `std` + `serde` tùy chọn để xuất trace cho `everystate`).
* `acr-crypto`: Chỉ phụ thuộc `rustls (>= 0.23.48)`, `aws-lc-rs`, `ml-dsa`, `slh-dsa`, `blake3`.
* `acr-proto`: Định nghĩa cấu trúc bản tin `prost` / `tonic` (dùng `tonic-tls` kết nối với `acr-crypto`).
* `acr-forges`: Phụ thuộc `acr-fsm` (types), `acr-crypto`, `reqwest` (PQC TLS).
* `acr-drivers`: Phụ thuộc `acr-fsm` (types), `acr-crypto` (verify image signature).
* `acr-cache`: Phụ thuộc `acr-proto` (REAPI v2), `acr-crypto` (verify cache capability token + AES-256-GCM).
* `acr-cli`: Điểm hội tụ duy nhất nối `HubReactor`, `SpokeAgent`, `CacheServer` thành một binary `acr`.

### 2.2. Luồng Dữ liệu Vòng đời 1 Pipeline (End-to-End Job Lifecycle)

1. **Ingest:** `ForgeAdapter` (ví dụ GitHub Scale Set Long-Poller hoặc Forgejo Poller) nhận thông báo có workflow job mới $\rightarrow$ chuẩn hóa thành `SchedulerEvent::EnqueueJob` đẩy vào kênh MPSC của `HubReactor`.
2. **State Transition:** `HubReactor` gọi `cluster_state.step(event)` và `cluster_state.step(ScheduleTick)`.
3. **Effect Emission:** `acr-fsm` kiểm tra toàn bộ bất biến (RAM, CPU, nhãn `runs-on`, Apple Darwin SLA) và trả về `SchedulerEffect::DispatchSignedPqcLease`.
4. **JIT Minting & PQC Signing:** Tầng Shell của Hub gọi `ForgeAdapter::mint_ephemeral_jit_config()` để lấy cấu hình runner dùng 1 lần, đồng thời dùng `PqcIdentity::sign_lease_token()` ký gói tin Lease + Cache Policy bằng **ML-DSA-65**, rồi đẩy xuống gRPC stream đang mở sẵn của Spoke đích.
5. **CoW Sandbox Boot:** `SpokeAgent` xác thực chữ ký **ML-DSA-65** của Hub trên Lease, khởi tạo proxy token cho `acr-cache`, rồi gọi `SandboxDriver::prepare_and_boot()` (nhân bản ổ đĩa bằng APFS `clonefile` hoặc mount EROFS + OverlayFS trên Cloud Hypervisor trong $< 200\text{ ms}$).
6. **Ack & Execution:** Spoke gửi `SpokeAckLeaseStart` về Hub. Bên trong VM, tiến trình runner kết nối lên GitHub/Forgejo chạy job; toàn bộ thao tác `actions/cache` hay `bazel`/`sccache` được định tuyến thẳng qua `vsock` / `169.254.1.1:9092` vào NVMe CAS của `acr-cache`.
7. **Deterministic Teardown:** Ngay khi tiến trình runner thoát (hoặc khi nhận `SendTeardownCommand` do hủy job), `SandboxDriver::destroy()` tắt ngay VMM và hủy lớp đĩa CoW, rồi mới báo `SpokeReportJobCompleted` / `SpokeConfirmLeaseReclaimed` để Hub cộng trả ngân sách CPU/RAM.

---

## 3. High-Level Abstractions: Các Trait Cốt lõi của Hệ thống

Phần này định nghĩa các hợp đồng giao tiếp (interfaces) chuẩn xác giữa lõi điều phối và thế giới bên ngoài. Bạn có thể đặt các trait này tại các crate tương ứng để các thành viên trong nhóm phát triển song song mà không giẫm chân nhau.

### 3.1. Trừu tượng hóa Đa Nền tảng Git (`crates/acr-forges/src/traits.rs`)

Giúp `acr` không bị khóa chặt vào GitHub như `runner-up`, đồng thời hỗ trợ cả GitHub Scale Sets lẫn Forgejo/Gitea trên cùng một cụm máy vật lý:

```rust
//! crates/acr-forges/src/traits.rs
use acr_fsm::{JobId, OsFamily, ResourceSpec};
use std::collections::BTreeSet;
use std::future::Future;

/// Sự kiện chuẩn hóa từ bất kỳ nền tảng Git nào (GitHub, GHES, Forgejo, Gitea, GitLab)
#[derive(Debug, Clone)]
pub enum ForgeJobEvent {
    JobQueued {
        forge_name: String,
        job_id: JobId,
        repo_full_name: String,
        required_os: OsFamily,
        required_labels: BTreeSet<String>,
        estimated_resources: ResourceSpec,
        /// Cờ cực kỳ quan trọng để ép cô lập MicroVM nghiêm ngặt và khóa quyền ghi Cache
        is_untrusted_fork_pr: bool,
        base_branch: String,
        head_scope: String,
    },
    JobCancelled {
        job_id: JobId,
    },
}

/// Gói cấu hình Ephemeral Runner dùng đúng 1 lần, tiêm vào RAM/vsock của Guest VM
#[derive(Debug, Clone)]
pub struct EphemeralRunnerCredentials {
    pub runner_agent_flavor: RunnerFlavor,
    /// Với GitHub: chuỗi mã hóa từ API `generate-jitconfig`.
    /// Với Forgejo/Gitea: token đăng ký ngắn hạn kèm cờ `--ephemeral`.
    pub encoded_jit_payload: Vec<u8>,
    pub forge_server_url: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RunnerFlavor {
    GitHubActionsRunner,
    ForgejoActRunner,
}

pub trait ForgeAdapter: Send + Sync + 'static {
    type Error: std::error::Error + Send + Sync + 'static;

    /// Định danh instance Forge (vd: "github-org-prod", "forgejo-internal")
    fn adapter_id(&self) -> &str;

    /// Chạy vòng lặp thu thập sự kiện (Scale Set long-polling hoặc Webhook queue consumer)
    /// và đẩy sự kiện chuẩn hóa về HubReactor.
    fn run_event_stream(
        &self,
        sink: tokio::sync::mpsc::Sender<ForgeJobEvent>,
        mut shutdown: tokio::sync::watch::Receiver<bool>,
    ) -> impl Future<Output = Result<(), Self::Error>> + Send;

    /// Xin cấp cấu hình JIT Ephemeral Runner ngay tại thời điểm Spoke đã được chọn.
    /// Đảm bảo không cần tạo sẵn idle runner đăng ký rác trên Forge.
    fn mint_ephemeral_credentials(
        &self,
        job_id: &JobId,
        assigned_runner_name: &str,
        labels: &BTreeSet<String>,
    ) -> impl Future<Output = Result<EphemeralRunnerCredentials, Self::Error>> + Send;
}
```

### 3.2. Trừu tượng hóa Tầng Ảo hóa Đa Hệ điều hành (`crates/acr-drivers/src/traits.rs`)

Thống nhất cách quản lý vòng đời cho **Cloud Hypervisor / Firecracker** (Linux), **Apple `Virtualization.framework`** (macOS), **Incus**, và **Kubernetes**:

```rust
//! crates/acr-drivers/src/traits.rs
use acr_fsm::{JobId, OsFamily, ResourceSpec};
use std::collections::BTreeMap;
use std::future::Future;
use std::path::PathBuf;

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct SandboxHandle {
    pub job_id: JobId,
    pub generation: u64,
    pub driver_instance_id: String,
    pub ephemeral_workspace_dir: PathBuf,
}

#[derive(Debug, Clone)]
pub struct SandboxBootSpec {
    pub job_id: JobId,
    pub generation: u64,
    pub guest_os: OsFamily,
    pub resources: ResourceSpec,
    /// Bắt buộc cô lập mức phần cứng (KVM/VZ hypervisor) thay vì OCI container nếu là PR từ fork lạ
    pub strict_vm_isolation: bool,
    /// Đường dẫn tới base image đã được xác thực chữ ký hậu lượng tử (ML-DSA-87 + SLH-DSA)
    pub verified_base_image: PathBuf,
    /// Image EROFS/SquashFS chứa sẵn runner & toolchain để mount Read-Only qua virtiofs
    pub shared_ro_toolchain_image: Option<PathBuf>,
    /// Biến môi trường nhạy cảm bơm qua vsock/MMDS (chứa JIT config + ACTIONS_CACHE_URL + PQC Cache Token)
    pub injected_secrets_env: BTreeMap<String, String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SandboxExitOutcome {
    Succeeded,
    Failed { exit_code: i32 },
    KilledByTeardown,
}

pub trait SandboxDriver: Send + Sync + 'static {
    type Error: std::error::Error + Send + Sync + 'static;

    fn driver_name(&self) -> &'static str;
    fn supported_guest_os(&self) -> &[OsFamily];

    /// Bước 1: Tạo CoW disk (APFS `clonefile` hoặc OverlayFS/ZFS clone) và boot VMM/Container.
    /// Yêu cầu mục tiêu hiệu năng: hoàn tất trong < 250ms, không gọi shell script trung gian.
    fn create_and_boot(
        &self,
        spec: SandboxBootSpec,
    ) -> impl Future<Output = Result<SandboxHandle, Self::Error>> + Send;

    /// Bước 2: Đợi tiến trình ephemeral runner bên trong guest kết thúc tự nhiên.
    fn wait_for_completion(
        &self,
        handle: &SandboxHandle,
    ) -> impl Future<Output = Result<SandboxExitOutcome, Self::Error>> + Send;

    /// Bước 3 (Idempotent & Fenced): Bắt buộc tắt VMM, thu hồi cgroup/TAP/vsock và xóa sạch CoW blocks.
    /// Hàm này PHẢI an toàn khi gọi lặp lại nhiều lần (phục vụ trạng thái `Reclaiming` trong TLA+).
    fn destroy_fenced(
        &self,
        handle: &SandboxHandle,
    ) -> impl Future<Output = Result<(), Self::Error>> + Send;

    /// Quét dọn các sandbox mồ côi khi daemon `acr spoke` vừa khởi động lại sau sự cố mất điện.
    fn sweep_orphans_on_startup(
        &self,
    ) -> impl Future<Output = Result<Vec<JobId>, Self::Error>> + Send;
}
```

### 3.3. Trừu tượng hóa Lõi Lưu trữ Remote Cache (`crates/acr-cache/src/traits.rs`)

Một tầng lưu trữ Content-Addressable Storage (CAS) duy nhất phục vụ đồng thời **Bazel REAPI v2 (gRPC)** và **GitHub/Forgejo `ACTIONS_CACHE_URL` (HTTP REST)**:

```rust
//! crates/acr-cache/src/traits.rs
use bytes::Bytes;
use futures_core::Stream;
use std::future::Future;
use std::pin::Pin;

/// Digest định danh nội dung chuẩn hóa (hỗ trợ SHA-256 cho chuẩn Bazel REAPI v2
/// và BLAKE3-256 / SHA-384 cho luồng nội bộ kháng lượng tử).
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct BlobDigest {
    pub hash_bytes: [u8; 32],
    pub size_bytes: u64,
}

pub type ByteChunkStream =
    Pin<Box<dyn Stream<Item = Result<Bytes, std::io::Error>> + Send + 'static>>;

pub trait CasStorageBackend: Send + Sync + 'static {
    type Error: std::error::Error + Send + Sync + 'static;

    /// Kiểm tra nhanh tập các blob chưa tồn tại (phục vụ trực tiếp `FindMissingBlobs` của Bazel REAPI)
    fn find_missing_blobs(
        &self,
        namespace: &str,
        digests: &[BlobDigest],
    ) -> impl Future<Output = Result<Vec<BlobDigest>, Self::Error>> + Send;

    /// Ghi streaming không giữ toàn bộ file trong RAM, tự động nén Zstd ở L1 NVMe
    /// và đẩy nền (write-behind) bản mã hóa AES-256-GCM lên L2 S3.
    fn put_blob_stream(
        &self,
        write_namespace: &str,
        expected: BlobDigest,
        stream: ByteChunkStream,
    ) -> impl Future<Output = Result<(), Self::Error>> + Send;

    /// Đọc theo thứ tự danh sách `read_namespaces` trong PQC Capability Token
    /// (ví dụ ưu tiên đọc `isolated/pr-42` trước, nếu miss mới fallback về `main`).
    fn get_blob_stream(
        &self,
        read_namespaces: &[String],
        digest: &BlobDigest,
    ) -> impl Future<Output = Result<Option<ByteChunkStream>, Self::Error>> + Send;
}
```

---

## 4. Thiết kế Vòng lặp Điều phối Sans-I/O Reactor (`HubReactor` & `SpokeAgent`)

Điểm mấu chốt để kết nối lõi `ClusterState` (trong `acr-fsm`) với mạng gRPC bất đồng bộ mà **không cần `Arc<Mutex<...>>` khóa chéo phức tạp** là mẫu thiết kế **Single-Writer Actor Reactor**:

```rust
//! crates/acr-cli/src/hub_reactor.rs (Mô hình điều phối trung tâm trên Hub)
use acr_crypto::PqcHubSigner;
use acr_fsm::{ClusterState, SchedulerEffect, SchedulerEvent, SpokeId};
use std::collections::HashMap;
use tokio::sync::mpsc;
use tokio::time::{Duration, interval};

/// Mỗi Spoke đang kết nối PQC mTLS có một kênh gửi bản tin riêng biệt
pub struct ConnectedSpokeChannel {
    pub tx: mpsc::Sender<acr_proto::HubToSpokeCommand>,
}

pub struct HubReactor {
    /// Trạng thái toàn cụm nằm gọn trong 1 luồng điều phối đơn (L1/L2 CPU cache friendly,
    /// xử lý > 100.000 bước chuyển trạng thái/giây không tốn chi phí lock contention).
    fsm: ClusterState,
    pqc_signer: PqcHubSigner,
    spoke_streams: HashMap<SpokeId, ConnectedSpokeChannel>,
    inbound_rx: mpsc::Receiver<SchedulerEvent>,
}

impl HubReactor {
    pub async fn run_loop(mut self) {
        let mut schedule_ticker = interval(Duration::from_millis(25));

        loop {
            tokio::select! {
                Some(event) = self.inbound_rx.recv() => {
                    let effects = self.fsm.step(event);
                    self.execute_effects(effects).await;

                    // Thử lập lịch ngay lập tức để đạt độ trễ sub-millisecond khi có job mới
                    let tick_effects = self.fsm.step(SchedulerEvent::ScheduleTick);
                    self.execute_effects(tick_effects).await;
                }
                _ = schedule_ticker.tick() => {
                    let effects = self.fsm.step(SchedulerEvent::ScheduleTick);
                    self.execute_effects(effects).await;
                }
                else => break,
            }
        }
    }

    async fn execute_effects(&mut self, effects: Vec<SchedulerEffect>) {
        for effect in effects {
            match effect {
                SchedulerEffect::DispatchSignedPqcLease {
                    spoke_id,
                    job_id,
                    generation,
                    guest_os,
                    resources,
                    isolate_microvm_strict,
                    spoke_pubkey_fp,
                    cache_policy,
                } => {
                    // Ký PQC Lease Token bằng ML-DSA-65 ràng buộc đúng khóa công khai của Spoke đích
                    let signed_token = self.pqc_signer.sign_lease_grant(
                        &job_id.0,
                        &spoke_id.0,
                        generation,
                        spoke_pubkey_fp,
                        &cache_policy.read_namespaces,
                        &cache_policy.write_namespace,
                    );

                    if let Some(chan) = self.spoke_streams.get(&spoke_id) {
                        let cmd = acr_proto::HubToSpokeCommand::launch_lease(
                            job_id.0,
                            generation,
                            guest_os,
                            resources,
                            isolate_microvm_strict,
                            signed_token,
                        );
                        // Nếu hàng đợi gRPC bị nghẽn hoặc đóng, vòng lặp mạng sẽ đẩy SpokeDisconnected vào inbound_rx
                        let _ = chan.tx.try_send(cmd);
                    }
                }
                SchedulerEffect::SendTeardownCommand {
                    spoke_id,
                    job_id,
                    generation,
                } => {
                    if let Some(chan) = self.spoke_streams.get(&spoke_id) {
                        let _ = chan.tx.try_send(
                            acr_proto::HubToSpokeCommand::fenced_teardown(job_id.0, generation),
                        );
                    }
                }
                SchedulerEffect::EmitConformanceTrace { .. } => {
                    // Bật khi chạy kiểm thử tích hợp hoặc chế độ audit trace
                }
            }
        }
    }
}
```

---

## 5. Triển khai `acr-crypto`: PQC mTLS (`rustls` + `aws-lc-rs`) & ML-DSA-65 Lease Token

Module này hiện thực hóa trực tiếp các yêu cầu bảo mật hậu lượng tử của Rust Foundation: ép buộc nhà cung cấp mật mã `aws_lc_rs` với trao đổi khóa lai **`X25519MLKEM768`**, mã hóa đối xứng **`AES-256-GCM`**, và chữ ký số chuẩn NIST FIPS 204 **`ML-DSA-65`** cho Lease & Cache Capability Token.

```rust
//! crates/acr-crypto/src/lib.rs
//! Tầng Mật mã Hậu Lượng Tử (Post-Quantum Cryptography) cho `action-runner` (`acr`).

use ml_dsa::{
    EncodedSigningKey, EncodedVerifyingKey, KeyGen, MlDsa65, Signature, SigningKey, VerifyingKey,
    signature::{Signer, Verifier},
};
use rustls::{
    ClientConfig, RootCertStore, ServerConfig,
    crypto::aws_lc_rs::{self, kx_group},
    pki_types::{CertificateDer, PrivateKeyDer},
};
use serde::{Deserialize, Serialize};
use std::sync::Arc;

#[derive(Debug, thiserror::Error)]
pub enum CryptoError {
    #[error("Lỗi cấu hình PQC TLS: {0}")]
    TlsConfig(#[from] rustls::Error),
    #[error("Chữ ký hậu lượng tử ML-DSA-65 không hợp lệ hoặc bị giả mạo")]
    InvalidPqcSignature,
    #[error("Token đã hết hạn hoặc sai Spoke đích")]
    TokenBindingMismatch,
    #[error("Lỗi tuần tự hóa payload token: {0}")]
    Serialization(String),
}

/// Khởi tạo `rustls::ServerConfig` cho Hub, ép buộc dùng `aws-lc-rs` với Hybrid ML-KEM
/// (`X25519MLKEM768`, `SECP256R1MLKEM768`) được đặt độ ưu tiên cao nhất và mTLS bắt buộc.
pub fn build_pqc_mtls_server_config(
    hub_cert_chain: Vec<CertificateDer<'static>>,
    hub_private_key: PrivateKeyDer<'static>,
    trusted_spoke_ca_roots: RootCertStore,
) -> Result<Arc<ServerConfig>, CryptoError> {
    let mut provider = aws_lc_rs::default_provider();
    // Khóa cứng thứ tự ưu tiên Key Exchange hậu lượng tử ở đầu danh sách
    provider.kx_groups = vec![
        kx_group::X25519MLKEM768,
        kx_group::SECP256R1MLKEM768,
        kx_group::X25519,
    ];

    let client_verifier =
        rustls::server::WebPkiClientVerifier::builder_with_provider(
            Arc::new(trusted_spoke_ca_roots),
            Arc::new(provider.clone()),
        )
        .build()
        .map_err(|e| rustls::Error::General(e.to_string()))?;

    let mut config = ServerConfig::builder_with_provider(Arc::new(provider))
        .with_protocol_versions(&[&rustls::version::TLS13])?
        .with_client_cert_verifier(client_verifier)
        .with_single_cert(hub_cert_chain, hub_private_key)?;

    config.alpn_protocols = vec![b"h2".to_vec()];
    Ok(Arc::new(config))
}

/// Khởi tạo `rustls::ClientConfig` cho Spoke kết nối hướng ra ngoài (Outbound PQC mTLS) về Hub.
pub fn build_pqc_mtls_client_config(
    spoke_cert_chain: Vec<CertificateDer<'static>>,
    spoke_private_key: PrivateKeyDer<'static>,
    trusted_hub_ca_roots: RootCertStore,
) -> Result<Arc<ClientConfig>, CryptoError> {
    let mut provider = aws_lc_rs::default_provider();
    provider.kx_groups = vec![
        kx_group::X25519MLKEM768,
        kx_group::SECP256R1MLKEM768,
    ];

    let mut config = ClientConfig::builder_with_provider(Arc::new(provider))
        .with_protocol_versions(&[&rustls::version::TLS13])?
        .with_root_certificates(trusted_hub_ca_roots)
        .with_client_auth_cert(spoke_cert_chain, spoke_private_key)?;

    config.alpn_protocols = vec![b"h2".to_vec()];
    Ok(Arc::new(config))
}

/// Cấu trúc Capability Claims dùng chung cho xác thực Lease trên Spoke và phân quyền `acr-cache`
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PqcLeaseClaims {
    pub job_id: String,
    pub spoke_id: String,
    pub generation: u64,
    /// Băm BLAKE3-256 khóa công khai của Spoke được cấp phát (chống chuyển tiếp token sang máy khác)
    pub bound_spoke_pubkey_fp: [u8; 32],
    pub cache_read_namespaces: Vec<String>,
    pub cache_write_namespace: String,
}

/// Gói Token nhị phân đã ký bằng chuẩn hậu lượng tử NIST FIPS 204 (ML-DSA-65)
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SignedPqcLeaseToken {
    pub payload_bytes: Vec<u8>,
    pub mldsa65_signature: Vec<u8>,
}

pub struct PqcHubSigner {
    signing_key: SigningKey<MlDsa65>,
    verifying_key: VerifyingKey<MlDsa65>,
}

impl PqcHubSigner {
    /// Sinh cặp khóa ML-DSA-65 mới cho Hub từ nguồn ngẫu nhiên hệ điều hành
    pub fn generate_new() -> Self {
        let mut rng = rand::rng();
        let kp = MlDsa65::key_gen(&mut rng);
        Self {
            signing_key: kp.signing_key().clone(),
            verifying_key: kp.verifying_key().clone(),
        }
    }

    pub fn export_verifying_key_bytes(&self) -> EncodedVerifyingKey<MlDsa65> {
        self.verifying_key.encode()
    }

    pub fn export_signing_key_bytes(&self) -> EncodedSigningKey<MlDsa65> {
        self.signing_key.encode()
    }

    /// Băm định danh khóa công khai bằng BLAKE3-256 (128-bit post-quantum collision resistance)
    pub fn pubkey_fingerprint(encoded_vk: &[u8]) -> [u8; 32] {
        *blake3::hash(encoded_vk).as_bytes()
    }

    pub fn sign_lease_grant(
        &self,
        job_id: &str,
        spoke_id: &str,
        generation: u64,
        bound_spoke_pubkey_fp: [u8; 32],
        cache_read_namespaces: &[String],
        cache_write_namespace: &str,
    ) -> SignedPqcLeaseToken {
        let claims = PqcLeaseClaims {
            job_id: job_id.to_owned(),
            spoke_id: spoke_id.to_owned(),
            generation,
            bound_spoke_pubkey_fp,
            cache_read_namespaces: cache_read_namespaces.to_vec(),
            cache_write_namespace: cache_write_namespace.to_owned(),
        };

        // Phân tách miền chữ ký (Domain Separation Context) tránh tấn công dùng chéo chữ ký
        let payload_bytes =
            serde_json::to_vec(&claims).expect("PqcLeaseClaims serialization is infallible");
        let mut message_to_sign = Vec::with_capacity(24 + payload_bytes.len());
        message_to_sign.extend_from_slice(b"ACR-PQC-LEASE-V1-MLDSA65:");
        message_to_sign.extend_from_slice(&payload_bytes);

        let sig: Signature<MlDsa65> = self.signing_key.sign(&message_to_sign);
        SignedPqcLeaseToken {
            payload_bytes,
            mldsa65_signature: sig.encode().as_slice().to_vec(),
        }
    }
}

/// Hàm xác thực chạy phía Spoke và `acr-cache` (không cần giữ khóa bí mật của Hub)
pub fn verify_pqc_lease_token(
    hub_verifying_key: &VerifyingKey<MlDsa65>,
    expected_local_spoke_fp: &[u8; 32],
    token: &SignedPqcLeaseToken,
) -> Result<PqcLeaseClaims, CryptoError> {
    let encoded_sig = token
        .mldsa65_signature
        .as_slice()
        .try_into()
        .map_err(|_| CryptoError::InvalidPqcSignature)?;
    let signature =
        Signature::<MlDsa65>::decode(&encoded_sig).ok_or(CryptoError::InvalidPqcSignature)?;

    let mut message_to_verify = Vec::with_capacity(24 + token.payload_bytes.len());
    message_to_verify.extend_from_slice(b"ACR-PQC-LEASE-V1-MLDSA65:");
    message_to_verify.extend_from_slice(&token.payload_bytes);

    hub_verifying_key
        .verify(&message_to_verify, &signature)
        .map_err(|_| CryptoError::InvalidPqcSignature)?;

    let claims: PqcLeaseClaims = serde_json::from_slice(&token.payload_bytes)
        .map_err(|e| CryptoError::Serialization(e.to_string()))?;

    if &claims.bound_spoke_pubkey_fp != expected_local_spoke_fp {
        return Err(CryptoError::TokenBindingMismatch);
    }

    Ok(claims)
}
```

---

## 6. Triển khai `acr-fsm` Conformance Harness: Kết nối `proptest` với `everystate conform`

Một đặc tả TLA+ dù chặt chẽ đến đâu cũng sẽ mất giá trị nếu code Rust thực tế trượt lệch khỏi mô hình theo thời gian. Đoạn mã dưới đây bổ sung **bộ xuất vết trạng thái chuẩn TLA+ (`TlaStateSnapshot`)** và bài kiểm thử sinh ngẫu nhiên hàng nghìn kịch bản rớt mạng, hủy job, ép tải macOS VM bằng **`proptest`**, đồng thời xuất ra tệp JSON trace để `everystate conform` đối chiếu từng bước chuyển với `specs/AcrScheduler.tla`.

```rust
//! crates/acr-fsm/tests/conformance_proptest.rs
//! Chạy kiểm thử bất biến ngẫu nhiên bằng `proptest` và sinh trace JSON cho `everystate conform`.

use acr_fsm::*;
use proptest::prelude::*;
use serde::Serialize;
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::Path;

/// Cấu trúc JSON ánh xạ chính xác từng biến `VARIABLES` trong `specs/AcrScheduler.tla`:
/// vars == <<jobState, spokeOnline, spokeFreeCpu, spokeFreeMem, leases>>
#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct TlaLeaseEntry {
    pub job: String,
    pub spoke: String,
    pub phase: &'static str,
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct TlaStateSnapshot {
    #[serde(rename = "jobState")]
    pub job_state: BTreeMap<String, &'static str>,
    #[serde(rename = "spokeOnline")]
    pub spoke_online: BTreeMap<String, bool>,
    #[serde(rename = "spokeFreeCpu")]
    pub spoke_free_cpu: BTreeMap<String, u32>,
    #[serde(rename = "spokeFreeMem")]
    pub spoke_free_mem: BTreeMap<String, u64>,
    pub leases: Vec<TlaLeaseEntry>,
}

#[derive(Debug, Clone, Serialize)]
pub struct ConformanceTraceFile {
    pub spec_module: &'static str,
    pub states: Vec<TlaStateSnapshot>,
}

/// Chiếu (project) trạng thái Rust `ClusterState` sang không gian biến của `AcrScheduler.tla`
fn project_to_tla_snapshot(
    cluster: &ClusterState,
    universe_jobs: &[&str],
) -> TlaStateSnapshot {
    let mut job_state = BTreeMap::new();
    for &jid in universe_jobs {
        let st = match cluster.jobs.get(&JobId(jid.to_owned())).map(|j| j.status) {
            None => "Idle",
            Some(JobStatus::Queued) => "Queued",
            Some(JobStatus::Leased) => "Leased",
            Some(JobStatus::Running) => "Running",
            Some(JobStatus::Done) => "Done",
            Some(JobStatus::Cancelled) => "Cancelled",
        };
        job_state.insert(jid.to_owned(), st);
    }

    let mut spoke_online = BTreeMap::new();
    let mut spoke_free_cpu = BTreeMap::new();
    let mut spoke_free_mem = BTreeMap::new();

    for (sid, s) in &cluster.spokes {
        spoke_online.insert(sid.0.clone(), s.online);
        // Quy đổi millicores (1000 = 1 unit) và MB (1024 = 1 unit) về đơn vị nguyên trong AcrScheduler.cfg
        spoke_free_cpu.insert(sid.0.clone(), s.free.cpu_millicores / 1000);
        spoke_free_mem.insert(sid.0.clone(), s.free.memory_mb / 1024);
    }

    let mut leases: Vec<TlaLeaseEntry> = cluster
        .leases_by_job
        .values()
        .map(|l| TlaLeaseEntry {
            job: l.job_id.0.clone(),
            spoke: l.spoke_id.0.clone(),
            phase: match l.phase {
                LeasePhase::PendingAck => "PendingAck",
                LeasePhase::Active => "Active",
                LeasePhase::Reclaiming => "Reclaiming",
            },
        })
        .collect();
    leases.sort_by(|a, b| a.job.cmp(&b.job).then(a.spoke.cmp(&b.spoke)));

    TlaStateSnapshot {
        job_state,
        spoke_online,
        spoke_free_cpu,
        spoke_free_mem,
        leases,
    }
}

/// Khởi tạo cụm máy khớp 100% với hằng số CONSTANTS trong `specs/AcrScheduler.cfg`
fn init_model_cluster() -> ClusterState {
    let mut state = ClusterState::new();
    state.step(SchedulerEvent::RegisterSpoke {
        id: SpokeId("s_linux".into()),
        host_os: OsFamily::Linux,
        labels: BTreeSet::new(),
        capacity: ResourceSpec {
            cpu_millicores: 6000,
            memory_mb: 6 * 1024,
            disk_mb: 100_000,
        },
        pqc_mldsa65_pubkey_fp: [0x11; 32],
    });
    state.step(SchedulerEvent::RegisterSpoke {
        id: SpokeId("s_mac".into()),
        host_os: OsFamily::Darwin,
        labels: BTreeSet::new(),
        capacity: ResourceSpec {
            cpu_millicores: 4000,
            memory_mb: 4 * 1024,
            disk_mb: 100_000,
        },
        pqc_mldsa65_pubkey_fp: [0x22; 32],
    });
    state
}

#[derive(Debug, Clone)]
enum FuzzOp {
    Enqueue(usize),
    Tick,
    AckStart(usize),
    Complete(usize),
    Cancel(usize),
    Disconnect(&'static str),
    Reconnect(&'static str),
    Reclaim(usize),
}

fn arb_fuzz_ops() -> impl Strategy<Value = Vec<FuzzOp>> {
    let single_op = prop_oneof![
        (0..3usize).prop_map(FuzzOp::Enqueue),
        Just(FuzzOp::Tick),
        (0..3usize).prop_map(FuzzOp::AckStart),
        (0..3usize).prop_map(FuzzOp::Complete),
        (0..3usize).prop_map(FuzzOp::Cancel),
        prop_oneof![Just("s_linux"), Just("s_mac")].prop_map(FuzzOp::Disconnect),
        prop_oneof![Just("s_linux"), Just("s_mac")].prop_map(FuzzOp::Reconnect),
        (0..3usize).prop_map(FuzzOp::Reclaim),
    ];
    prop::collection::vec(single_op, 1..80)
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(500))]
    #[test]
    fn prop_fsm_respects_all_tla_invariants_under_chaos(ops in arb_fuzz_ops()) {
        const JOBS: [&str; 3] = ["j_linux_1", "j_mac_1", "j_mac_2"];
        let mut cluster = init_model_cluster();

        for op in ops {
            match op {
                FuzzOp::Enqueue(idx) => {
                    let jid = JOBS[idx];
                    let req_os = if jid.contains("mac") { OsFamily::Darwin } else { OsFamily::Linux };
                    cluster.step(SchedulerEvent::EnqueueJob {
                        id: JobId(jid.into()),
                        required_os: req_os,
                        required_labels: BTreeSet::new(),
                        resources: ResourceSpec {
                            cpu_millicores: 2000,
                            memory_mb: 2 * 1024,
                            disk_mb: 10_000,
                        },
                        is_untrusted_fork: idx == 2,
                        base_branch: "main".into(),
                        head_scope: if idx == 2 { "fork/pr-99".into() } else { "main".into() },
                    });
                }
                FuzzOp::Tick => {
                    cluster.step(SchedulerEvent::ScheduleTick);
                }
                FuzzOp::AckStart(idx) => {
                    let jid = JobId(JOBS[idx].into());
                    if let Some(l) = cluster.leases_by_job.get(&jid).cloned() {
                        cluster.step(SchedulerEvent::SpokeAckLeaseStart {
                            job_id: jid,
                            spoke_id: l.spoke_id,
                            generation: l.generation,
                        });
                    }
                }
                FuzzOp::Complete(idx) => {
                    let jid = JobId(JOBS[idx].into());
                    if let Some(l) = cluster.leases_by_job.get(&jid).cloned() {
                        cluster.step(SchedulerEvent::SpokeReportJobCompleted {
                            job_id: jid,
                            spoke_id: l.spoke_id,
                            generation: l.generation,
                        });
                    }
                }
                FuzzOp::Cancel(idx) => {
                    cluster.step(SchedulerEvent::CancelJob {
                        job_id: JobId(JOBS[idx].into()),
                    });
                }
                FuzzOp::Disconnect(sid) => {
                    cluster.step(SchedulerEvent::SpokeDisconnected {
                        spoke_id: SpokeId(sid.into()),
                    });
                }
                FuzzOp::Reconnect(sid) => {
                    cluster.step(SchedulerEvent::SpokeReconnected {
                        spoke_id: SpokeId(sid.into()),
                    });
                }
                FuzzOp::Reclaim(idx) => {
                    let jid = JobId(JOBS[idx].into());
                    if let Some(l) = cluster.leases_by_job.get(&jid).cloned() {
                        cluster.step(SchedulerEvent::SpokeConfirmLeaseReclaimed {
                            job_id: jid,
                            spoke_id: l.spoke_id,
                            generation: l.generation,
                        });
                    }
                }
            }

            // Khẳng định cả 4 nhóm bất biến TLA+ đều giữ vững sau TỪNG bước chuyển hỗn loạn
            prop_assert_eq!(cluster.check_invariants(), Ok(()));
        }
    }
}

#[test]
fn export_deterministic_trace_for_everystate_conform() {
    const JOBS: [&str; 3] = ["j_linux_1", "j_mac_1", "j_mac_2"];
    let mut cluster = init_model_cluster();
    let mut snapshots = vec![project_to_tla_snapshot(&cluster, &JOBS)];

    let mut record_step = |c: &mut ClusterState, ev: SchedulerEvent| {
        c.step(ev);
        assert_eq!(c.check_invariants(), Ok(()));
        let snap = project_to_tla_snapshot(c, &JOBS);
        // Chỉ ghi nhận khi có bước chuyển trạng thái thực sự (bỏ qua stuttering step)
        if snapshots.last() != Some(&snap) {
            snapshots.push(snap);
        }
    };

    // Kịch bản kiểm chứng đầy đủ: Enqueue -> Assign -> Disconnect -> Reconnect -> Reclaim -> Re-assign -> Complete
    record_step(
        &mut cluster,
        SchedulerEvent::EnqueueJob {
            id: JobId("j_mac_1".into()),
            required_os: OsFamily::Darwin,
            required_labels: BTreeSet::new(),
            resources: ResourceSpec {
                cpu_millicores: 2000,
                memory_mb: 2 * 1024,
                disk_mb: 10_000,
            },
            is_untrusted_fork: false,
            base_branch: "main".into(),
            head_scope: "main".into(),
        },
    );
    record_step(&mut cluster, SchedulerEvent::ScheduleTick);

    let gen1 = cluster.leases_by_job[&JobId("j_mac_1".into())].generation;
    record_step(
        &mut cluster,
        SchedulerEvent::SpokeAckLeaseStart {
            job_id: JobId("j_mac_1".into()),
            spoke_id: SpokeId("s_mac".into()),
            generation: gen1,
        },
    );

    // Mô phỏng rớt mạng Spoke macOS giữa lúc đang chạy pipeline Xcode
    record_step(
        &mut cluster,
        SchedulerEvent::SpokeDisconnected {
            spoke_id: SpokeId("s_mac".into()),
        },
    );
    record_step(
        &mut cluster,
        SchedulerEvent::SpokeReconnected {
            spoke_id: SpokeId("s_mac".into()),
        },
    );
    record_step(
        &mut cluster,
        SchedulerEvent::SpokeConfirmLeaseReclaimed {
            job_id: JobId("j_mac_1".into()),
            spoke_id: SpokeId("s_mac".into()),
            generation: gen1,
        },
    );

    // Lập lịch lại an toàn sau khi đã fence & thu hồi xong máy ảo cũ
    record_step(&mut cluster, SchedulerEvent::ScheduleTick);
    let gen2 = cluster.leases_by_job[&JobId("j_mac_1".into())].generation;
    record_step(
        &mut cluster,
        SchedulerEvent::SpokeAckLeaseStart {
            job_id: JobId("j_mac_1".into()),
            spoke_id: SpokeId("s_mac".into()),
            generation: gen2,
        },
    );
    record_step(
        &mut cluster,
        SchedulerEvent::SpokeReportJobCompleted {
            job_id: JobId("j_mac_1".into()),
            spoke_id: SpokeId("s_mac".into()),
            generation: gen2,
        },
    );

    let out_dir = Path::new("../../target/traces");
    fs::create_dir_all(out_dir).expect("create trace output dir");
    let trace_doc = ConformanceTraceFile {
        spec_module: "AcrScheduler",
        states: snapshots,
    };
    let json = serde_json::to_string_pretty(&trace_doc).expect("serialize trace");
    fs::write(out_dir.join("scheduler_run_01.json"), json).expect("write trace file");
}
```

---

## 7. Hướng dẫn Khởi tạo Nhanh & Kiểm thử tại Local

Khi kết hợp **File 1 (`action-runner-architecture-and-specs.md`)** và **File 2 (tài liệu này)**, bạn đã có trọn bộ thiết kế và khung mã nguồn cho MVP đầu tiên của `action-runner` (`acr`). Bạn có thể dựng ngay workspace trên máy theo thứ tự sau:

### 7.1. Cấu trúc thư mục chuẩn khi khởi tạo repo `action-runner`

```text
action-runner/
├── Cargo.toml                          # Workspace manifest chuẩn PQC (Mục 7.1 của File 1)
├── scripts/
│   └── verify-pqc.sh                   # Gate kiểm tra cấm `ring` & bắt buộc `prefer-post-quantum`
├── specs/
│   ├── AcrScheduler.tla                # Đặc tả hình thức TLA+ (Mục 5.1 của File 1)
│   └── AcrScheduler.cfg                # Cấu hình Invariants & Liveness (Mục 5.2 của File 1)
└── crates/
    ├── acr-fsm/
    │   ├── Cargo.toml                  # dev-dependencies: proptest, serde, serde_json
    │   ├── src/lib.rs                  # Lõi Sans-I/O ClusterState (Mục 6 của File 1)
    │   └── tests/
    │       └── conformance_proptest.rs # Fuzzing + Trace Exporter (Mục 6 của File 2)
    ├── acr-crypto/
    │   ├── Cargo.toml                  # rustls 0.23.48 (aws-lc-rs), ml-dsa, blake3, rand
    │   └── src/lib.rs                  # PQC mTLS & ML-DSA-65 Lease Token (Mục 5 của File 2)
    ├── acr-forges/
    │   └── src/traits.rs               # ForgeAdapter trait (Mục 3.1 của File 2)
    ├── acr-drivers/
    │   └── src/traits.rs               # SandboxDriver trait (Mục 3.2 của File 2)
    ├── acr-cache/
    │   └── src/traits.rs               # CasStorageBackend trait (Mục 3.3 của File 2)
    └── acr-cli/
        └── src/hub_reactor.rs          # Single-Writer HubReactor (Mục 4 của File 2)
```

### 7.2. Lệnh chạy kiểm chứng toàn trình

```bash
# 1. Kiểm chứng toán học đặc tả TLA+ bằng everystate
everystate specs/AcrScheduler.tla

# 2. Chạy 500 kịch bản chaos property-based testing và xuất JSON trace từ code Rust
cargo test -p acr-fsm

# 3. Đối chiếu vết chạy thực tế của code Rust với mô hình TLA+
everystate conform specs/AcrScheduler.tla target/traces/scheduler_run_01.json

# 4. Kiểm thử chữ ký hậu lượng tử ML-DSA-65 & cấu hình Hybrid ML-KEM TLS 1.3
cargo test -p acr-crypto

# 5. Quét kiểm định cây phụ thuộc đạt chuẩn Post-Quantum của Rust Foundation
bash scripts/verify-pqc.sh
```