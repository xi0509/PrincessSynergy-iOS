//
//  SetupViewController.swift
//  首次启动的导入向导
//

import UIKit
import UniformTypeIdentifiers

final class SetupViewController: UIViewController {

    var onInstalled: (() -> Void)?

    private let progressView = UIProgressView(progressViewStyle: .default)
    private let statusLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var pickZipButton: UIButton!
    private var pickFolderButton: UIButton!
    private var isImporting = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.05, green: 0.04, blue: 0.09, alpha: 1)
        buildUI()
        autoImportDroppedPackage()
    }

    private var didAutoImport = false

    /// 用爱思助手/文件 App 把 game.zip 丢进 Documents 时自动开始导入，省掉一次点击
    private func autoImportDroppedPackage() {
        guard !didAutoImport, !isImporting else { return }
        let zip = GameLibrary.shared.documents.appendingPathComponent("game.zip")
        guard FileManager.default.fileExists(atPath: zip.path) else { return }
        didAutoImport = true
        statusLabel.text = "发现 Documents/game.zip，自动导入…"
        importZip(zip)
    }

    override var prefersStatusBarHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }

    private func buildUI() {
        let title = UILabel()
        title.text = "プリンセスシナジー"
        title.font = .systemFont(ofSize: 30, weight: .heavy)
        title.textColor = .white
        title.textAlignment = .center

        let subtitle = UILabel()
        subtitle.text = "iOS 移植版 · 首次启动请导入游戏数据"
        subtitle.font = .systemFont(ofSize: 15, weight: .medium)
        subtitle.textColor = UIColor(white: 1, alpha: 0.72)
        subtitle.textAlignment = .center

        let steps = UILabel()
        steps.numberOfLines = 0
        steps.text = """
        1. 在电脑上运行 scripts/prepare_game.py，生成 build/game.zip（解密 + 音频转 AAC）
        2. 把 game.zip 通过「文件」App / 隔空投送 / iTunes 文件共享 放进本 App
        3. 点下面的「选择 game.zip」导入，等待解压完成
        4. 想换包或重新导入：删除 App 内 Documents/Game 目录后重启即可

        也可以直接把解压后的 www 目录整体拷进 Documents/Game/www，再点「选择 www 文件夹」。
        """
        steps.font = .systemFont(ofSize: 13)
        steps.textColor = UIColor(white: 1, alpha: 0.8)
        steps.textAlignment = .left
        steps.backgroundColor = UIColor(white: 1, alpha: 0.06)
        steps.layer.cornerRadius = 12
        steps.layer.masksToBounds = true

        // UILabel 没有内边距，用容器包一层
        let stepsContainer = UIView()
        stepsContainer.backgroundColor = UIColor(white: 1, alpha: 0.06)
        stepsContainer.layer.cornerRadius = 12
        steps.translatesAutoresizingMaskIntoConstraints = false
        steps.backgroundColor = .clear
        stepsContainer.addSubview(steps)
        NSLayoutConstraint.activate([
            steps.leadingAnchor.constraint(equalTo: stepsContainer.leadingAnchor, constant: 14),
            steps.trailingAnchor.constraint(equalTo: stepsContainer.trailingAnchor, constant: -14),
            steps.topAnchor.constraint(equalTo: stepsContainer.topAnchor, constant: 12),
            steps.bottomAnchor.constraint(equalTo: stepsContainer.bottomAnchor, constant: -12)
        ])

        pickZipButton = makeButton(title: "选择 game.zip", primary: true)
        pickZipButton.addTarget(self, action: #selector(pickZipTapped), for: .touchUpInside)

        pickFolderButton = makeButton(title: "选择 www 文件夹", primary: false)
        pickFolderButton.addTarget(self, action: #selector(pickFolderTapped), for: .touchUpInside)

        progressView.progressTintColor = UIColor(red: 0.62, green: 0.48, blue: 1.0, alpha: 1)
        progressView.trackTintColor = UIColor(white: 1, alpha: 0.12)
        progressView.progress = 0
        progressView.isHidden = true

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = UIColor(white: 1, alpha: 0.6)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        statusLabel.text = "等待导入…"

        spinner.hidesWhenStopped = true
        spinner.color = .white

        let buttons = UIStackView(arrangedSubviews: [pickZipButton, pickFolderButton])
        buttons.axis = .horizontal
        buttons.spacing = 12
        buttons.distribution = .fillEqually

        let stack = UIStackView(arrangedSubviews: [title, subtitle, stepsContainer, buttons, progressView, statusLabel])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        view.addSubview(spinner)
        spinner.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8)
        ])
        let preferredWidth = stack.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.7)
        preferredWidth.priority = .defaultLow
        preferredWidth.isActive = true
    }

    private func makeButton(title: String, primary: Bool) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        button.setTitleColor(primary ? .white : UIColor(white: 1, alpha: 0.85), for: .normal)
        button.backgroundColor = primary
            ? UIColor(red: 0.45, green: 0.32, blue: 0.92, alpha: 1)
            : UIColor(white: 1, alpha: 0.1)
        button.layer.cornerRadius = 12
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return button
    }

    // MARK: - 选择文件

    @objc private func pickZipTapped() {
        guard !isImporting else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.zip], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    @objc private func pickFolderTapped() {
        guard !isImporting else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    // MARK: - 导入

    private enum ImportKind {
        case zip(URL)
        case folder(URL)
    }

    func importZip(_ url: URL) {
        guard !isImporting else { return }
        startImport(.zip(url))
    }

    private func importFolder(_ url: URL) {
        guard !isImporting else { return }
        startImport(.folder(url))
    }

    private func startImport(_ kind: ImportKind) {
        isImporting = true
        setBusy(true)
        DispatchQueue.global(qos: .userInitiated).async {
            let progress: (Double, String) -> Void = { value, message in
                DispatchQueue.main.async { self.updateProgress(value, message) }
            }
            do {
                switch kind {
                case .zip(let url):
                    try GameLibrary.shared.install(zipAt: url, progress: progress)
                case .folder(let url):
                    try GameLibrary.shared.install(folder: url, progress: progress)
                }
                DispatchQueue.main.async { self.finish(nil) }
            } catch {
                DispatchQueue.main.async { self.finish(error) }
            }
        }
    }

    private func updateProgress(_ value: Double, _ message: String) {
        progressView.isHidden = false
        progressView.setProgress(Float(max(0, min(1, value))), animated: true)
        statusLabel.text = "\(Int(value * 100))% · \(message)"
    }

    private func setBusy(_ busy: Bool) {
        pickZipButton.isEnabled = !busy
        pickFolderButton.isEnabled = !busy
        pickZipButton.alpha = busy ? 0.4 : 1
        pickFolderButton.alpha = busy ? 0.4 : 1
        if busy {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
    }

    private func finish(_ error: Error?) {
        isImporting = false
        setBusy(false)
        if let error = error {
            progressView.isHidden = true
            statusLabel.text = "导入失败"
            let alert = UIAlertController(title: "导入失败", message: error.localizedDescription,
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
            present(alert, animated: true)
        } else {
            progressView.setProgress(1, animated: true)
            statusLabel.text = "导入完成，正在启动…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.onInstalled?()
            }
        }
    }
}

extension SetupViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        if url.hasDirectoryPath {
            importFolder(url)
        } else {
            importZip(url)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        NSLog("[PS] 用户取消了文件选择")
    }
}
