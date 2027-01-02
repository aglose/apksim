// Auto Layout, view controllers, gestures and animation.
import UIKit

final class LoginController: UIViewController, UITextFieldDelegate, UIGestureRecognizerDelegate {
  private let stack: UIStackView = {
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 12
    stack.alignment = .fill
    stack.distribution = .fillEqually
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()
  private let nameField = UITextField()
  private let button = UIButton(type: .system)
  private var bottom: NSLayoutConstraint?
  private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(hideKeyboard))
  var onLogin: ((String) -> Void)?

  override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

  override func loadView() {
    view = UIScrollView()
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = UIColor { traits in traits.userInterfaceStyle == .dark ? .black : .white }
    nameField.placeholder = "Name"
    nameField.borderStyle = .roundedRect
    nameField.returnKeyType = .done
    nameField.autocapitalizationType = .none
    nameField.textContentType = .username
    nameField.keyboardType = .emailAddress
    nameField.delegate = self
    button.setTitle(NSLocalizedString("Sign in", comment: "Button"), for: .normal)
    button.setTitleColor(.white, for: [.normal, .highlighted])
    button.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .semibold)
    button.addTarget(self, action: #selector(signIn(_:)), for: .touchUpInside)
    button.addAction(UIAction { [weak self] action in self?.view.endEditing(true) }, for: .primaryActionTriggered)
    button.layer.cornerRadius = 8
    button.layer.cornerCurve = .continuous
    button.layer.borderColor = UIColor.separator.cgColor
    view.addSubview(stack)
    [nameField, button].forEach(stack.addArrangedSubview)
    stack.setCustomSpacing(24, after: nameField)

    let guide = view.safeAreaLayoutGuide
    let bottom = stack.bottomAnchor.constraint(lessThanOrEqualTo: guide.bottomAnchor, constant: -16)
    bottom.priority = .defaultHigh
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 32),
      stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
      stack.widthAnchor.constraint(equalTo: guide.widthAnchor, multiplier: 0.8),
      button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
      bottom,
    ])
    self.bottom = bottom
    button.setContentHuggingPriority(.required, for: .vertical)
    button.setContentCompressionResistancePriority(UILayoutPriority(749), for: .horizontal)
    NSLayoutConstraint(item: button, attribute: .centerX, relatedBy: .equal, toItem: view, attribute: .centerX, multiplier: 1, constant: 0)
      .isActive = true
    view.addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "H:|-[a]-|", options: [], metrics: nil, views: ["a": button]))

    tap.delegate = self
    tap.numberOfTapsRequired = 1
    view.addGestureRecognizer(tap)
    let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
    view.addGestureRecognizer(pan)
    view.isUserInteractionEnabled = true

    NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow(_:)),
                                           name: UIResponder.keyboardWillShowNotification, object: nil)
    navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
    navigationItem.largeTitleDisplayMode = .always
    navigationController?.navigationBar.prefersLargeTitles = true
  }

  override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated) }
  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    (view as? UIScrollView)?.contentInset.bottom = view.safeAreaInsets.bottom
  }
  override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
    super.viewWillTransition(to: size, with: coordinator)
    coordinator.animate(alongsideTransition: { _ in self.view.layoutIfNeeded() }, completion: nil)
  }
  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) { view.setNeedsDisplay() }
    stack.axis = traitCollection.horizontalSizeClass == .compact ? .vertical : .horizontal
  }
  override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
    if segue.identifier == "detail", let detail = segue.destination as? LoginController { detail.onLogin = onLogin }
  }

  @objc private func keyboardWillShow(_ notification: Notification) {
    guard let info = notification.userInfo,
          let frame = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue,
          let duration = info[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval,
          let curve = info[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt else { return }
    bottom?.constant = -frame.height
    UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, UIView.AnimationOptions(rawValue: curve << 16)],
                   animations: { self.view.layoutIfNeeded() }, completion: { finished in print(finished) })
  }

  @objc private func hideKeyboard() { view.endEditing(true) }
  @objc private func close() { dismiss(animated: true, completion: nil) }

  @objc private func pan(_ gesture: UIPanGestureRecognizer) {
    let translation = gesture.translation(in: view)
    switch gesture.state {
    case .began, .changed:
      stack.transform = CGAffineTransform(translationX: translation.x, y: translation.y).rotated(by: .pi / 8)
    case .ended, .cancelled:
      UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: gesture.velocity(in: view).y / 100,
                     options: .curveEaseOut) { self.stack.transform = .identity }
    default: break
    }
  }

  @IBAction func signIn(_ sender: UIButton) {
    guard let name = nameField.text, !name.isEmpty else {
      let alert = UIAlertController(title: "No name", message: nil, preferredStyle: .alert)
      alert.addTextField { $0.placeholder = "Name" }
      alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in print(alert?.textFields?.first?.text ?? "") })
      alert.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
      alert.popoverPresentationController?.sourceView = sender
      alert.popoverPresentationController?.sourceRect = sender.bounds
      present(alert, animated: true)
      return
    }
    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    onLogin?(name)
  }

  func textFieldShouldReturn(_ textField: UITextField) -> Bool { textField.resignFirstResponder() }
  func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
    guard let text = textField.text, let changed = Range(range, in: text) else { return true }
    return text.replacingCharacters(in: changed, with: string).count < 20
  }
  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                         shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { touch.view != button }
}

final class Container: UIViewController {
  func show(_ child: UIViewController) {
    children.forEach { $0.willMove(toParent: nil); $0.view.removeFromSuperview(); $0.removeFromParent() }
    addChild(child)
    child.view.frame = view.bounds
    view.insertSubview(child.view, at: 0)
    child.didMove(toParent: self)
    child.modalPresentationStyle = .overFullScreen
    child.modalTransitionStyle = .crossDissolve
    if let sheet = child.sheetPresentationController {
      sheet.detents = [.medium(), .large()]
      sheet.prefersGrabberVisible = true
      sheet.selectedDetentIdentifier = .medium
    }
  }

  func animate(_ view: UIView) {
    UIView.transition(with: view, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) { view.isHidden.toggle() }
    UIView.animateKeyframes(withDuration: 1, delay: 0, options: .calculationModeCubic) {
      UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.5) { view.alpha = 0 }
    }
    let animator = UIViewPropertyAnimator(duration: 0.4, curve: .easeInOut) { view.center = .zero }
    animator.addCompletion { position in if position == .end { view.removeFromSuperview() } }
    animator.startAnimation(afterDelay: 0.1)
    animator.fractionComplete = 0.5

    let spin = CABasicAnimation(keyPath: "transform.rotation.z")
    spin.fromValue = 0
    spin.toValue = CGFloat.pi * 2
    spin.duration = 1
    spin.repeatCount = .infinity
    spin.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    spin.isRemovedOnCompletion = false
    spin.fillMode = .forwards
    view.layer.add(spin, forKey: "spin")
    let gradient = CAGradientLayer()
    gradient.colors = [UIColor.red.cgColor, UIColor.blue.cgColor]
    gradient.locations = [0, 1]
    gradient.startPoint = CGPoint(x: 0, y: 0.5)
    view.layer.insertSublayer(gradient, at: 0)
    view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    CATransaction.setCompletionBlock { gradient.removeFromSuperlayer() }
    CATransaction.commit()
  }
}
