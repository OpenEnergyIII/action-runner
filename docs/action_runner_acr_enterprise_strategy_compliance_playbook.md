# Action-Runner (`acr`) — Chiến Lược Thương Mại Hóa Enterprise, Tuân Thủ Dữ Liệu Nội Địa & Lộ Trình Dogfooding Từ Investtal

> **Định vị thương mại:** *Sovereign, Zero-Trust & Post-Quantum Ready CI/CD Build & Cache Fabric*
>
> **Giai đoạn 0 (Reference Case):** Thay thế và nâng cấp cụm GARM hiện hữu tại **Investtal (PropTech / Bất động sản)**
>
> **Thị trường mục tiêu dài hạn:**
> 1. **High-Compute Product / Mobile / Game Studios** (Tải build nặng trên macOS Apple Silicon, Rust, C++, Unity/Unreal, Monorepo).
> 2. **Regulated Financial & Insurance Institutions** (VC, FinTech, InsurTech, Ngân hàng số) chịu ràng buộc khắt khe về **ISO 27001, SOC 2 Type II, PCI-DSS v4.0** và **Chủ quyền dữ liệu nội địa (Luật Bảo vệ dữ liệu cá nhân số 91/2025/QH15 & Luật An ninh mạng)**.

---

## Mục Lục

1. [Tầm nhìn Chiến lược: Vì sao CI/CD Nội địa & Tuân thủ là "Mỏ vàng" B2B?](#1-tầm-nhìn-chiến-lược-vì-sao-cicd-nội-địa--tuân-thủ-là-mỏ-vàng-b2b)
2. [Giai đoạn 0 — Kế hoạch Dogfooding tại Investtal (Chuyển đổi không gián đoạn từ GARM)](#2-giai-đoạn-0--kế-hoạch-dogfooding-tại-investtal-chuyển-đổi-không-gián-đạo-từ-garm)
3. [Kiến trúc Chủ quyền Dữ liệu Nội địa (Data Residency) & Bảo vệ Dữ liệu Cá nhân](#3-kiến-trúc-chủ-quyền-dữ-liệu-nội-địa-data-residency--bảo-vệ-dữ-liệu-cá-nhân)
4. [Ma trận Ánh xạ Tính năng Kỹ thuật của `acr` sang Chuẩn Tuân thủ Quốc tế](#4-ma-trận-ánh-xạ-tính-năng-kỹ-thuật-của-acr-sang-chuẩn-tuân-thủ-quốc-tế)
5. [Chiến lược Chinh phục 2 Phân khúc Khách hàng Mục tiêu (ICP Playbook)](#5-chiến-lược-chinh-phục-2-phân-khúc-khách-hàng-mục-tiêu-icp-playbook)
6. [Đóng gói Sản phẩm (Open-Core vs. Enterprise) & Dịch vụ Tư vấn/Triển khai](#6-đóng-gói-sản-phẩm-open-core-vs-enterprise--dịch-vụ-tư-vấntriển-khai)
7. [Lộ trình Thực thi 12 Tháng & Bộ Chỉ số Đo lường (KPIs)](#7-lộ-trình-thực-thi-12-tháng--bộ-chỉ-số-đo-lường-kpis)

---

## 1. Tầm nhìn Chiến lược: Vì sao CI/CD Nội địa & Tuân thủ là "Mỏ vàng" B2B?

Nhiều tổ chức FinTech, Bảo hiểm, Quỹ đầu tư (VC) và cả các nền tảng PropTech như **Investtal** đầu tư rất mạnh để đặt Database sản phẩm tại Data Center trong nước (Viettel IDC, FPT, CMC, VNPT hoặc Private Cloud vùng nội địa), nhưng lại **bỏ ngỏ một lỗ hổng lớn về tuần chuyển dữ liệu ở tầng CI/CD**:

1. **Rò rỉ Dữ liệu & Bí mật qua Đám mây Nước ngoài:** Khi chạy CI/CD trên SaaS Runner công cộng hoặc đẩy build cache/test artifacts lên GitHub Cache (đặt tại Mỹ/Singapore), các thông tin nhạy cảm như mã nguồn lõi, khóa ký ứng dụng, schema tài chính, dữ liệu kiểm thử (đôi khi lẫn PII/dữ liệu giao dịch chưa ẩn danh triệt để) hoặc log lỗi đi ra khỏi biên giới lãnh thổ mà không có đánh giá tác động chuyển dữ liệu xuyên biên giới.
2. ** Áp lực Pháp lý Thực tế từ năm 2026:** Với việc **Luật Bảo vệ dữ liệu cá nhân (Luật số 91/2025/QH15)** chính thức có hiệu lực từ ngày `01/01/2026` (cùng Nghị định hướng dẫn và quy định báo cáo sự cố trong khung 72 giờ), dữ liệu tài chính, tín dụng, vị trí tài sản, giấy tờ định danh (eKYC/CCCD) đều nằm trong nhóm **dữ liệu cá nhân nhạy cảm**. Mọi công cụ DevSecOps giúp doanh nghiệp **giữ 100% quá trình biên dịch, kiểm thử, lưu trữ cache và khóa bí mật nằm gọn trong hạ tầng nội địa** mà vẫn dùng được giao diện GitHub/GitLab/Forgejo quen thuộc sẽ giải quyết trực tiếp bài toán đau đầu nhất của CTO và DPO (Data Protection Officer).
3. **Điểm giao thoa hoàn hảo giữa Hiệu năng & Tuân thủ:**
   * Các **Studio Product/Mobile/Game** cần `acr` vì **tốc độ & chi phí** (Apple Silicon VZ + APFS `clonefile` + NVMe Bazel/`ACTIONS_CACHE_URL` tốc độ LAN).
   * Các **Tổ chức Tài chính (VC, FinTech) & Bảo hiểm** cần `acr` vì **cô lập phần cứng, chủ quyền dữ liệu nội địa và bằng chứng kiểm toán PQC**.
   * Cùng một lõi kiến trúc Rust + `everystate` + PQC của `acr` phục vụ trọn vẹn cả hai nhu cầu này mà không phải phân mảnh mã nguồn.

---

## 2. Giai đoạn 0 — Kế hoạch Dogfooding tại Investtal (Chuyển đổi không gián đoạn từ GARM)

Việc **Investtal** đang vận hành **GARM** trên thực tế là một lợi thế cực lớn: bạn đã sở hữu sẵn hạ tầng Incus/Linux, hiểu rõ các pain points vận hành của GARM, và có sẵn tải công việc thực tế của một sản phẩm Bất động sản (xử lý dữ liệu tài sản, bản đồ/vị trí, hồ sơ pháp lý/tài chính khách hàng, web/mobile app pipelines) để làm **Case Study số 0 ("Zero-to-One Proof")**.

### 2.1. Những điểm nghẽn của GARM tại Investtal mà `acr` sẽ giải quyết trực diện

| Vấn đề hiện tại với GARM | Giải pháp nâng cấp bằng `action-runner` (`acr`) tại Investtal | Chỉ số đo lường cần thu thập làm Case Study |
| :--- | :--- | :--- |
| **Tài nguyên tĩnh & Overhead của Pool** (`min-idle-runners` giữ sẵn tài nguyên ngay cả khi ít việc, hoặc đợi boot lâu khi hết pool) | **Dynamic Bin-Packing + CoW Boot $< 200\text{ ms}$:** Không cần giữ VM rỗi tốn RAM; dùng chung image EROFS read-only cho toàn bộ runner trên máy chủ. | Giảm $40\%\text{--}60\%$ mức sử dụng RAM/Disk trung bình trên cùng dàn server Investtal. |
| **Mở rộng sang macOS Build cho Mobile App phức tạp** (GARM gắn chặt với Incus/Cloud-init trên Linux) | **Cắm thêm 1 máy Mac mini M4 chạy `acr spoke`:** Quản lý chung từ chính `acr hub` hiện tại, build song song cả iOS lẫn Linux ARM64 microVM. | Rút ngắn thời gian build iOS/Mobile và loại bỏ hoàn toàn chi phí thuê macOS cloud runner. |
| **Phụ thuộc vào GitHub Cache qua đường truyền quốc tế** (Chậm vào giờ cao điểm hoặc đứt cáp quang biển, giới hạn $10\text{ GB}$) | **Triển khai `acr-cache` nội bộ (L1 NVMe + L2 S3 nội địa):** Tự động bắt toàn bộ `ACTIONS_CACHE_URL` và `sccache`/Docker layer ngay trong mạng LAN của Investtal. | Tăng tốc độ kéo/đẩy cache gấp $5\text{--}15$ lần; miễn nhiễm 100% khi đường truyền quốc tế nghẽn. |
| **Thiếu bằng chứng kiểm toán mức mật mã cho từng bản build** | **PQC mTLS + ML-DSA Signed Build Log:** Mọi pipeline của Investtal đều lưu dấu vết xác thực hậu lượng tử phục vụ bảo mật dữ liệu khách hàng BĐS. | Sẵn sàng hồ sơ kỹ thuật chuẩn ISO 27001 / bảo vệ dữ liệu cá nhân cho chính Investtal. |

### 2.2. Chiến lược Chuyển đổi Song song 4 Bước (Strangler Fig Migration)

Không tắt GARM đột ngột làm ảnh hưởng đội ngũ kỹ thuật của Investtal; thay vào đó thực hiện chuyển dịch từng bước trong 4 tuần:

1. **Tuần 1 — Tái sử dụng Hạ tầng Incus sẵn có:** Viết `IncusSocketDriver` làm một trong những driver đầu tiên của `acr spoke` bên cạnh `CloudHypervisorDriver`. Điều này cho phép `acr` chạy song song ngay trên cùng máy chủ Linux đang cài Incus của GARM tại Investtal mà không cần cài lại hệ điều hành chủ.
2. **Tuần 2 — Phân luồng bằng Nhãn (`runs-on: [acr-investtal, linux-x64]`):** Đăng ký một Runner Scale Set (hoặc pool nhãn riêng) cho `acr hub`. Chuyển thử nghiệm 2 pipeline nặng nhất của Investtal sang nhãn mới và bật `acr-cache` chặn `ACTIONS_CACHE_URL` về ổ NVMe cục bộ.
3. **Tuần 3 — Bổ sung Spoke macOS & Chế độ Chaos Testing:** Đưa thêm node macOS (nếu Investtal có build mobile/cross-platform) và chạy bộ kiểm chứng `everystate conform` đối chiếu toàn bộ log lập lịch thực tế của Investtal với đặc tả `AcrScheduler.tla`.
4. **Tuần 4 — Hạ tải hoàn toàn GARM & Đóng gói Báo cáo Định lượng:** Chuyển 100% repositories của Investtal sang `acr`, tắt daemon GARM, và xuất bản bài viết kỹ thuật chi tiết: *"Cách Investtal thay thế GARM bằng trình điều phối Rust kiểm chứng hình thức (TLA+) & Post-Quantum, cắt giảm X% RAM và tăng tốc CI gấp Y lần"*.

---

## 3. Kiến trúc Chủ quyền Dữ liệu Nội địa (Data Residency) & Bảo vệ Dữ liệu Cá nhân

Đây là **"Vũ khí bán hàng chủ lực" (Killer Enterprise Feature)** khi bạn làm việc với các quỹ VC, công ty Chứng khoán, FinTech, Bảo hiểm và Ngân hàng tại Việt Nam cũng như khu vực Đông Nam Á.

### 3.1. Mô hình "Split-Plane Sovereignty": Code Host Linh hoạt, Dữ liệu & Thực thi 100% Nội địa

Nhiều doanh nghiệp FinTech vẫn muốn dùng GitHub Enterprise Cloud để tận dụng hệ sinh thái công cụ review code, nhưng **CISO và Pháp chế cấm tuyệt đối dữ liệu nhạy cảm, khóa bí mật sản xuất (Production Secrets) và bản build rời khỏi Data Center tại Việt Nam**. `acr` giải quyết bài toán này bằng kiến trúc **Zero-Outbound-Artifact**:

```
       [ Biên giới mạng Quốc tế / Cloud ]
  GitHub.com / GitHub Enterprise Cloud (Chỉ giữ điều phối sự kiện Job)
                      ^
                      | 1. Chỉ truyền siêu dữ liệu điều phối (Job ID, Labels)
                      |    qua kết nối Outbound HTTPS từ trong ra ngoài.
======================|========================================================
       [ Biên giới Hạ tầng Nội địa Việt Nam (On-Prem / Viettel IDC / FPT / CMC) ]
                      |
             +--------+--------+
             |     acr hub     | <--- Kiểm toán chính sách & Ký PQC Lease (ML-DSA-65)
             +--------+--------+
                      | 2. PQC mTLS (Hybrid ML-KEM: X25519MLKEM768)
        +-------------+-------------+
        |                           |
        v                           v
+---------------+           +---------------+
| acr spoke (1) |           | acr spoke (2) |
| Linux MicroVM |           | macOS AppleVZ |
+-------+-------+           +-------+-------+
        |                           |
        +-------------+-------------+
                      | 3. Toàn bộ Cache, Secrets, Test Data (PII masked),
                      |    Container Images & Build Artifacts KHÔNG BAO GIỜ đi ra Internet!
                      v
     +--------------------------------------------------+
     | Hạ tầng Lưu trữ & Bảo mật Nội địa của Khách hàng  |
     | - `acr-cache` L1 NVMe + L2 S3 Nội địa (AES-256)  |
     | - Vault / KMS Nội địa & Harbor Registry Nội bộ   |
     +--------------------------------------------------+
```

### 3.2. Bốn Cơ chế Kỹ thuật Bảo vệ Dữ liệu Cá nhân (Tuân thủ Luật số 91/2025/QH15)

1. **Chặn Rò rỉ Cache & Artifact Xuyên biên giới (`Geo-Fenced Cache & Artifact Interceptor`):**
   * Chế độ `strict_domestic_residency = true` trên `acr spoke` tự động chặn ở mức network namespace mọi kết nối từ bên trong runner tới các tên miền lưu trữ đám mây công cộng (`*.blob.core.windows.net`, `results-receiver.actions.githubusercontent.com`, `s3.amazonaws.com` ngoài danh sách trắng).
   * Đồng thời ép toàn bộ `actions/cache` và `actions/upload-artifact` định tuyến trong suốt về kho Object Storage chuẩn S3 đặt tại Data Center Việt Nam, mã hóa nghỉ bằng **AES-256-GCM** với khóa do doanh nghiệp tự giữ (BYOK / HSM nội địa).
2. **Xóa Dữ liệu Tức thì & Không thể Khôi phục sau mỗi Job (`Cryptographic Ephemeral Shredding`):**
   * Trong các pipeline kiểm thử tự động (E2E/Integration Test) của FinTech/Bảo hiểm có xử lý dữ liệu mô phỏng hoặc dữ liệu nhạy cảm: mỗi microVM được cấp một khóa mã hóa đĩa tạm thời (ephemeral volume key) lưu duy nhất trên RAM. Ngay khi job kết thúc, `acr spoke` hủy khóa trong RAM và discard toàn bộ CoW blocks — đảm bảo không một mảnh dữ liệu cá nhân nào còn tồn dư trên ổ cứng vật lý.
3. **Quét & Ngăn chặn Lộ lọt PII / Secret trong Build Logs (`In-Flight Log Redaction`):**
   * Trước khi log thực thi được đẩy ngược lên giao diện web của GitHub/GitLab, luồng proxy trên `acr` có thể chạy bộ lọc tốc độ cao (dựa trên Rust regex/Aho-Corasick) để tự động che (mask) số CCCD, số điện thoại, email khách hàng, số thẻ tín dụng (PAN) và khóa bí mật nếu lập trình viên vô tình `println!` ra màn hình console.
4. **Hỗ trợ Báo cáo Sự cố trong Khung 72 Giờ:**
   * Đáp ứng yêu cầu khắt khe của Luật Bảo vệ dữ liệu cá nhân (báo cáo chi tiết trong vòng 72 giờ khi có sự cố): mọi phiên thực thi trên `acr` đều ghi lại biên bản bất biến (Immutable Audit Log ký bằng **ML-DSA-65**) gồm danh sách kết nối mạng (DNS/IP egress) mà từng step trong pipeline đã gọi tới, giúp đội SOC truy vết nguyên nhân gốc chỉ trong vài phút thay vì vài tuần.

---

## 4. Ma trận Ánh xạ Tính năng Kỹ thuật của `acr` sang Chuẩn Tuân thủ Quốc tế

Khi đi tư vấn và chào bán gói **Enterprise** cho ngân hàng, FinTech, quỹ VC hay công ty bảo hiểm, bảng ánh xạ dưới đây giúp bộ phận An toàn thông tin (InfoSec / Compliance Auditor) duyệt ngân sách nhanh chóng:

| Khung tiêu chuẩn | Yêu cầu kiểm soát trọng tâm (Control Requirement) | Cách `action-runner` (`acr`) đáp ứng tự động ở mức Kiến trúc | Bằng chứng xuất ra cho Kiểm toán viên (Audit Artifact) |
| :--- | :--- | :--- | :--- |
| **ISO/IEC 27001:2022** | **A.8.31** (Tách biệt môi trường phát triển, kiểm thử và vận hành)<br>**A.8.24** (Sử dụng mật mã an toàn) | Mỗi job chạy trong một MicroVM / Apple VZ hoàn toàn mới; phân tách quyền đọc/ghi cache theo nhánh (`main` vs `PR`); mật mã hậu lượng tử **ML-KEM + ML-DSA + AES-256-GCM**. | Báo cáo cấu hình chính sách nhánh & Biên bản kiểm định cây phụ thuộc PQC (`verify-pqc.sh`). |
| **SOC 2 Type II** | **CC6.1 / CC6.6** (Kiểm soát truy cập logic & ranh giới mạng)<br>**CC8.1** (Quản lý thay đổi phần mềm - Change Management) | Zero-Trust Outbound Stream (không mở cổng SSH/inbound trên Spoke); cấp phát JIT Ephemeral Token dùng 1 lần; chứng thực nguồn gốc bản build theo chuẩn **SLSA Build Level 3**. | Tệp chứng thực **SLSA Provenance JSON** được ký bằng khóa ML-DSA của `acr hub` cho từng bản release. |
| **PCI-DSS v4.0.1** | **Req 6.3 / 6.4** (Bảo vệ pipeline phát triển phần mềm thanh toán)<br>**Req 3.5 / 4.2** (Bảo vệ dữ liệu nhạy cảm trên đường truyền & lưu trữ)<br>**Req 10.2** (Nhật ký kiểm toán tự động) | Cô lập mạng Egress theo danh sách trắng (chống tấn công chuỗi cung ứng thay đổi mã thanh toán); TLS 1.3 hậu lượng tử bắt buộc; che số thẻ PAN trên log; hủy ổ đĩa CoW ngay khi xong job. | Nhật ký Egress Network Flow theo từng `job_id` + Biên bản hủy tài nguyên (`Reclaimed` trace). |
| **Luật BVDLCN VN** *(91/2025/QH15)* | Lưu trữ & xử lý dữ liệu nhạy cảm an toàn, kiểm soát chuyển dữ liệu ra nước ngoài, truy vết sự cố trong 72h. | Chế độ **Data Residency Lock** giữ toàn bộ Cache, Artifacts, Secrets và quá trình thực thi tại máy chủ ở Việt Nam; lọc PII khỏi log gửi ra cloud ngoài nước. | Báo cáo **Data Residency Attestation** chứng minh $0\text{ byte}$ artifact/cache rời khỏi cụm S3 nội địa. |

---

## 5. Chiến lược Chinh phục 2 Phân khúc Khách hàng Mục tiêu (ICP Playbook)

Mỗi nhóm khách hàng có một "nút bấm quyết định mua hàng" khác nhau. Dưới đây là kịch bản tiếp cận riêng biệt cho từng nhóm:

### 5.1. Phân khúc A: Doanh nghiệp Product / Mobile / Game (Tải Build Nặng)

* **Chân dung:** Studio phát triển Game (Unity, Unreal Engine, C++), Super-App / Mobile Product lớn (iOS Xcode + Android Gradle/Kotlin), các công ty công nghệ dùng Rust / C++ / Go monorepo.
* **Nỗi đau cốt lõi:**
  1. Thời gian build PR kéo dài $30\text{--}90$ phút làm giảm năng suất đội ngũ kỹ sư đắt giá.
  2. Chi phí thuê macOS runner và dung lượng cache/egress trên cloud lên tới hàng nghìn đến hàng chục nghìn USD/tháng.
  3. Tự dựng Mac mini truyền thống bằng Jenkins/script thủ công liên tục gặp lỗi đầy ổ cứng, xung đột phiên bản Xcode/CocoaPods/SPM và treo máy.
* **Thông điệp chào hàng (Value Proposition):**
  > *"Biến dàn Mac mini M4 và máy chủ Linux bare-metal của bạn thành đám mây CI/CD tự động nhanh hơn gấp 3–5 lần SaaS Runner: nhân bản máy ảo macOS sạch 100% trong 50 mili-giây bằng APFS `clonefile`, tích hợp sẵn Bazel & GitHub Actions Remote Cache tốc độ ổ cứng NVMe 10Gbps ngay trong mạng LAN."*
* **Mồi câu kỹ thuật (Lead Magnet):** Công cụ đo benchmark miễn phí so sánh thời gian build Xcode / Rust / Unity trước và sau khi bật `acr-cache` nội bộ.

### 5.2. Phân khúc B: Tổ chức Tài chính (VC, FinTech, Chứng khoán) & Bảo hiểm

* **Chân dung:** Công ty FinTech (cổng thanh toán, ví điện tử, cho vay/scoring), công ty Bảo hiểm số (InsurTech), Quỹ đầu tư mạo hiểm (VC — đặc biệt có nhu cầu chuẩn hóa bảo mật cho toàn bộ danh mục công ty được đầu tư / Portfolio Companies).
* **Nỗi đau cốt lõi:**
  1. Đang bị đoàn kiểm toán PCI-DSS v4.0, ISO 27001 hoặc Ngân hàng Nhà nước / cơ quan quản lý nhắc nhở về rủi ro dùng runner dùng chung (shared persistent runners) hoặc lưu artifact/cache ở đám mây nước ngoài.
  2. Đội DevSecOps nội bộ quá tải khi phải tự vá lỗi bảo mật cho hàng loạt Jenkins agent hoặc cụm Kubernetes cồng kềnh.
* **Thông điệp chào hàng (Value Proposition):**
  > *"Hạ tầng CI/CD Zero-Trust đạt chuẩn kiểm toán tài chính & Luật Bảo vệ dữ liệu cá nhân: mỗi bản build chạy trên một MicroVM cô lập phần cứng tự hủy sau khi chạy, mã hóa hậu lượng tử (Post-Quantum), giữ 100% mã nguồn, cache và dữ liệu kiểm thử trong lãnh thổ Việt Nam kèm biên bản chứng thực tự động cho kiểm toán viên."*
* **Đòn bẩy bán hàng qua Quỹ VC (Channel Multiplier):** Tư vấn và triển khai mẫu cho 1 công ty trong danh mục của quỹ VC, sau đó hợp tác cùng Giám đốc Công nghệ / CISO của quỹ VC để đưa `acr` thành **"Chuẩn hạ tầng DevSecOps khuyến nghị"** cho 10–20 startup FinTech/SaaS trong danh mục đầu tư của họ nhằm giảm rủi ro pháp lý cho quỹ.

---

## 6. Đóng gói Sản phẩm (Open-Core vs. Enterprise) & Dịch vụ Tư vấn/Triển khai

Để vừa xây dựng được uy tín cộng đồng mã nguồn mở toàn cầu, vừa tạo nguồn doanh thu B2B nghiêm túc và bền vững, ranh giới giữa bản **Open-Source** và bản **Enterprise + Consulting** nên được phân định rõ ràng theo nguyên tắc: *"Cá nhân & Đội nhỏ dùng miễn phí mọi tính năng hiệu năng cốt lõi; Doanh nghiệp trả tiền cho Quản trị tập trung, Tuân thủ pháp lý, Bảo mật nâng cao & Chuyên gia đồng hành"*.

### 6.1. Bảng Phân tách Tính năng Sản phẩm

| Nhóm tính năng | `acr Core` (Open-Source: Apache-2.0) | `acr Enterprise & Sovereign Edition` (Commercial License) |
| :--- | :--- | :--- |
| **Điều phối & Lập lịch** | Single Hub + Đa Spoke, lõi `acr-fsm` kiểm chứng bằng `everystate`, PQC mTLS mặc định. | **High-Availability Hub Cluster** (Raft/Postgres HA), lập lịch đa vùng Data Center, ưu tiên hàng đợi theo phòng ban (Quota/Fair-share). |
| **Ảo hóa & Nền tảng** | Linux (Firecracker/Cloud Hypervisor/Incus), macOS (`Virtualization.framework`), GitHub & Forgejo. | Hỗ trợ đầy đủ GitHub Enterprise Server, GitLab Self-Managed, chính sách định tuyến phần cứng chuyên dụng (GPU passthrough cho AI/Game build). |
| **Remote Caching** | `acr-cache` L1 NVMe cục bộ + L2 S3 đơn lẻ (Bazel REAPI v2 & `ACTIONS_CACHE_URL`). | **Phân cụm Cache P2P liên Spoke**, mã hóa BYOK/HSM nội địa, bảng điều khiển phân tích tỷ lệ Cache Hit & dung lượng tiết kiệm theo từng repo. |
| **Tuân thủ & Bảo mật (Compliance)** | Cô lập MicroVM cơ bản, chống Cache Poisoning theo nhánh. | **Chế độ Data Residency Lock**, bộ lọc Egress Firewall theo domain (eBPF), tự động che PII/PAN trên build log, xuất biên bản **SLSA Level 3 & Audit Log ký số ML-DSA**, tích hợp SSO/OIDC/RBAC. |
| **Quản lý Base Image** | Người dùng tự đóng gói rootfs / macOS raw image. | Kho **Verified Golden Images** cập nhật định kỳ (vá CVE Linux kernel, cập nhật Xcode/SDK mới nhất) được ký xác thực hậu lượng tử (**ML-DSA-87 + SLH-DSA**). |

### 6.2. Ba Gói Dịch vụ Tư vấn & Triển khai Đóng gói Sẵn (High-Margin Services)

1. **Gói 1 — "CI/CD Sovereign & FinOps Audit" (1–2 Tuần | Phễu mở đầu ít rào cản):**
   * Rà soát toàn bộ kiến trúc CI/CD hiện hữu của doanh nghiệp dưới 2 góc độ: **Lãng phí hiệu năng/chi phí** và **Rủi ro tuân thủ (ISO 27001 / PCI-DSS / Luật BVDLCN 2026)**.
   * Bàn giao báo cáo định lượng ROI (số tiền tiết kiệm được + danh sách lỗ hổng rò rỉ dữ liệu qua runner/cache) kèm bản thiết kế kiến trúc mục tiêu. Nếu khách hàng ký tiếp Gói 2, khấu trừ phí Gói 1 vào hợp đồng triển khai.
2. **Gói 2 — "Turnkey Sovereign Build Fabric Setup" (3–6 Tuần | Dự án Triển khai Trọn gói):**
   * Trực tiếp thiết kế, cài đặt và tối ưu cụm máy chủ bare-metal Linux và/hoặc dàn Mac mini tại Data Center của khách hàng (hoặc Private Cloud nội địa).
   * Triển khai `acr Enterprise`, tích hợp S3 nội địa cho Remote Cache, kết nối Vault/KMS nội bộ, cấu hình tường lửa Egress và chuyển đổi các pipeline phức tạp nhất (iOS/Android/Unity/Rust/Microservices).
   * Bàn giao bộ tài liệu bằng chứng kiểm toán (Compliance Evidence Pack) và đào tạo đội ngũ Platform/DevSecOps của khách hàng.
3. **Gói 3 — "Annual Enterprise Subscription & Managed Golden Images" (Thuê bao Định kỳ Hàng năm - ARR):**
   * Cấp bản quyền `acr Enterprise` theo số lượng node vật lý (Spoke).
   * Duy trì luồng cập nhật **Verified Base Images** (đặc biệt giá trị với các công ty Mobile/Game và FinTech không muốn mất 2–3 ngày mỗi khi Apple ra Xcode mới hoặc có lỗ hổng CVE nghiêm trọng trên Linux).
   * Hỗ trợ SLA phản hồi sự cố hạ tầng build và cập nhật các mẫu báo cáo tuân thủ mới.

---

## 7. Lộ trình Thực thi 12 Tháng & Bộ Chỉ số Đo lường (KPIs)

### Quý 1 (Tháng 1 – Tháng 3): Xây dựng MVP & Dogfooding Thành công tại Investtal
* Hoàn thiện `acr-fsm` (đạt 100% kiểm chứng `everystate` & `everystate conform`), `acr-crypto` (100% chuẩn PQC theo script của Rust Foundation), `IncusDriver` + `CloudHypervisorDriver` và `acr-cache` (L1 NVMe + `ACTIONS_CACHE_URL` interceptor).
* Chuyển đổi hoàn toàn hệ thống CI/CD của **Investtal** từ GARM sang `acr`.
* **KPI cột mốc:** Vận hành ổn định $\ge 1.000$ lượt chạy pipeline thực tế tại Investtal với $0$ Zombie VM, giảm $\ge 50\%$ thời gian kéo/đẩy cache.

### Quý 2 (Tháng 4 – Tháng 6): Hoàn thiện macOS Apple Silicon VZ & Ra mắt Mã nguồn mở `acr Core`
* Hoàn thiện `DarwinVzDriver` (`Virtualization.framework` + APFS `clonefile`) và cổng gRPC **Bazel REAPI v2** cho `acr-cache`.
* Công bố mã nguồn mở `acr Core` kèm Case Study thực tế của Investtal và bài phân tích sâu về Formal Verification (`everystate`) + Post-Quantum Security trong hạ tầng CI/CD.
* Tiếp cận và chốt **2 Founding Design Partners** đầu tiên:
  * *Partner 1:* Một studio Mobile/Game hoặc Product công nghệ có tải build macOS/Rust/C++ lớn.
  * *Partner 2:* Một doanh nghiệp FinTech/Bảo hiểm đang chuẩn bị đánh giá PCI-DSS / ISO 27001 / tuân thủ dữ liệu nội địa.

### Quý 3 (Tháng 7 – Tháng 9): Xây dựng Bộ Tính năng Tuân thủ (`acr Enterprise`) từ Nhu cầu Thực chiến
* Phát triển mô-đun **Data Residency Lock**, bộ lọc **Egress Domain Policy (eBPF)**, **PII/PAN Log Redactor** và trình xuất chứng thực **SLSA Provenance ký bằng ML-DSA**.
* Chuẩn hóa quy trình triển khai Gói dịch vụ **"Turnkey Sovereign Build Fabric Setup"** để rút ngắn thời gian onboard một khách hàng doanh nghiệp mới xuống còn $< 3$ tuần.

### Quý 4 (Tháng 10 – Tháng 12): Mở rộng Thương mại Hóa qua Kênh Đối tác Kiểm toán & Quỹ VC
* Thiết lập quan hệ đối tác với các đơn vị tư vấn/đánh giá bảo mật (ISO 27001 / PCI-DSS QSA tại Việt Nam và khu vực) cùng đội ngũ Tech/Ops của các quỹ VC: khi họ phát hiện khách hàng hoặc startup trong danh mục có rủi ro ở tầng CI/CD và lưu trữ dữ liệu build, `acr` trở thành giải pháp hạ tầng được giới thiệu trực tiếp.
* **KPI cột mốc cuối năm:** 3–5 khách hàng doanh nghiệp trả phí bản quyền định kỳ (ARR) + dòng tiền dương bền vững từ gói Tư vấn & Setup chuyên sâu.