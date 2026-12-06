import SwiftUI
import PhotosUI
import SwiftData
import UniformTypeIdentifiers

public struct InputBarView: View {
    @ObservedObject public var viewModel: ChatViewModel
    public let session: Conversation
    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var connection = ConnectionManager.shared
    
    @State private var showingPhotoPicker = false
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showingCamera = false
    @State private var showingFilePicker = false
    @State private var selectedAttachmentForDetail: MessageAttachment? = nil
    @State private var inputHeight: CGFloat = 36
    
    public init(viewModel: ChatViewModel, session: Conversation) {
        self.viewModel = viewModel
        self.session = session
    }
    
    public var body: some View {
        VStack(spacing: 6) {
            // Multimodal Image Attachment Preview Strip (up to 5 photos)
            if !viewModel.pendingImages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(viewModel.pendingImages) { pending in
                            ZStack(alignment: .topTrailing) {
                                Image(uiImage: pending.image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 56, height: 56)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(Color.white.opacity(0.35), lineWidth: 1)
                                    )
                                    .shadow(color: Color.black.opacity(0.18), radius: 4, x: 0, y: 2)
                                
                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.76)) {
                                        viewModel.removePendingImage(id: pending.id)
                                    }
                                } label: {
                                    ZStack {
                                        Color.clear
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 18))
                                            .foregroundColor(.white)
                                            .background(Circle().fill(Color.black.opacity(0.75)))
                                    }
                                }
                                .offset(x: 6, y: -6)
                                .accessibilityLabel("Remove photo")
                            }
                        }
                        
                        if viewModel.pendingImages.count < ChatViewModel.maxImageAttachments {
                            Menu {
                                Button {
                                    showingPhotoPicker = true
                                } label: {
                                    Label("Photo Library", systemImage: "photo.on.rectangle")
                                }
                                
                                Button {
                                    showingCamera = true
                                } label: {
                                    Label("Take Photo", systemImage: "camera")
                                }
                            } label: {
                                VStack(spacing: 2) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(.secondary)
                                    Text("\(viewModel.pendingImages.count)/\(ChatViewModel.maxImageAttachments)")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(.secondary)
                                }
                                .frame(width: 56, height: 56)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color(white: 0.5).opacity(0.12))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                                                .foregroundColor(Color.secondary.opacity(0.4))
                                        )
                                )
                            }
                            .accessibilityLabel("Add another photo")
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 4)
                }
                .transition(.scale.combined(with: .opacity))
            }
            
            // Document Attachment Preview Strip
            if !viewModel.pendingAttachments.isEmpty {
                AttachmentPreviewBar(
                    attachments: viewModel.pendingAttachments,
                    onRemove: { index in
                        viewModel.removeAttachment(at: index)
                    },
                    onTapAttachment: { attachment in
                        selectedAttachmentForDetail = attachment
                    }
                )
                .padding(.horizontal, 16)
            }
            
            // Detached Floating Liquid Glass Input Island
            HStack(alignment: .bottom, spacing: 8) {
                // Media / Attachment Menu
                Menu {
                    Button {
                        if viewModel.pendingImages.count >= ChatViewModel.maxImageAttachments {
                            viewModel.alertTitle = "Attachment Limit"
                            viewModel.errorMessage = "You can attach up to \(ChatViewModel.maxImageAttachments) photos per message."
                            viewModel.showErrorAlert = true
                        } else {
                            showingPhotoPicker = true
                        }
                    } label: {
                        Label("Photo Library", systemImage: "photo.on.rectangle")
                    }
                    
                    Button {
                        if viewModel.pendingImages.count >= ChatViewModel.maxImageAttachments {
                            viewModel.alertTitle = "Attachment Limit"
                            viewModel.errorMessage = "You can attach up to \(ChatViewModel.maxImageAttachments) photos per message."
                            viewModel.showErrorAlert = true
                        } else {
                            showingCamera = true
                        }
                    } label: {
                        Label("Take Photo", systemImage: "camera")
                    }
                    
                    Button {
                        showingFilePicker = true
                    } label: {
                        Label("Attach File / Text Doc", systemImage: "doc")
                    }
                    
                    Button {
                        pasteFromClipboard()
                    } label: {
                        Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                }
                .accessibilityLabel("Attach media or document")
                .glassButtonStyle()
                
                // Text Input
                ChatInputTextView(
                    text: $viewModel.inputText,
                    dynamicHeight: $inputHeight,
                    placeholder: "Message HomeAI...",
                    minHeight: 36,
                    maxHeight: 110,
                    onPasteImage: { image in
                        viewModel.attachImage(image)
                    },
                    onPasteTextAttachment: { text, fileName in
                        viewModel.addTextAttachment(text: text, fileName: fileName)
                    },
                    onCommit: {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        viewModel.handleEnterKey(isShiftPressed: false, session: session, modelContext: modelContext)
                    }
                )
                .frame(height: inputHeight)
                
                // Send or Stop Button
                if viewModel.isGenerating || ConnectionManager.shared.activeGeneratingSessionID != nil {
                    Button {
                        viewModel.stopGeneration()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .accessibilityLabel("Stop generating response")
                    .glassProminentButtonStyle()
                    .tint(.red)
                } else {
                    let hasInput = !viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || !viewModel.pendingAttachments.isEmpty
                        || !viewModel.pendingImages.isEmpty
                    Button {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        viewModel.sendMessage(in: session, modelContext: modelContext)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .accessibilityLabel("Send message")
                    .glassProminentButtonStyle()
                    .disabled(!hasInput)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .liquidGlassFloatingIsland(cornerRadius: 24)
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        }
        .photosPicker(
            isPresented: $showingPhotoPicker,
            selection: $selectedPhotoItems,
            maxSelectionCount: max(1, ChatViewModel.maxImageAttachments - viewModel.pendingImages.count),
            matching: .images
        )
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    do {
                        if let data = try await item.loadTransferable(type: Data.self),
                           let uiImage = UIImage(data: data) {
                            await MainActor.run {
                                viewModel.attachImage(uiImage)
                            }
                        }
                    } catch {
                        AppLogger.chat.error("Failed to load photo item: \(error.localizedDescription)")
                    }
                }
                await MainActor.run {
                    selectedPhotoItems = []
                }
            }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            CameraPicker { image in
                viewModel.attachImage(image)
            }
        }
        .sheet(isPresented: $showingFilePicker) {
            DocumentPicker { url in
                viewModel.addDocumentAttachment(url: url)
            }
        }
        .sheet(item: $selectedAttachmentForDetail) { attachment in
            AttachmentDetailView(attachment: attachment)
        }
        .chatPasteDestination { image in
            viewModel.attachImage(image)
        }
        .onDrop(of: [.image], isTargeted: nil) { providers in
            var handled = false
            for provider in providers {
                if provider.canLoadObject(ofClass: UIImage.self) {
                    handled = true
                    _ = provider.loadObject(ofClass: UIImage.self) { image, _ in
                        if let uiImage = image as? UIImage {
                            DispatchQueue.main.async {
                                viewModel.attachImage(uiImage)
                            }
                        }
                    }
                }
            }
            return handled
        }
    }
    
    private func pasteFromClipboard() {
        if let images = UIPasteboard.general.images, !images.isEmpty {
            for image in images {
                viewModel.attachImage(image)
            }
            return
        }
        
        if let image = UIPasteboard.general.image {
            viewModel.attachImage(image)
            return
        }
        
        let imageTypes = [
            "public.png",
            "public.jpeg",
            "public.heic",
            "public.tiff",
            "com.compuserve.gif",
            "public.image"
        ]
        for type in imageTypes {
            if let data = UIPasteboard.general.data(forPasteboardType: type),
               let image = UIImage(data: data) {
                viewModel.attachImage(image)
                return
            }
        }
        
        if let itemProviders = UIPasteboard.general.itemProviders as [NSItemProvider]? {
            var handledImage = false
            for provider in itemProviders {
                if provider.canLoadObject(ofClass: UIImage.self) {
                    handledImage = true
                    provider.loadObject(ofClass: UIImage.self) { object, _ in
                        if let image = object as? UIImage {
                            DispatchQueue.main.async {
                                viewModel.attachImage(image)
                            }
                        }
                    }
                }
            }
            if handledImage { return }
        }
        
        if let string = UIPasteboard.general.string, !string.isEmpty {
            if DiagnosticDataProcessor.shouldAttachAsDocument(text: string) {
                let fileName = DiagnosticDataProcessor.suggestedFileName(for: string)
                viewModel.addTextAttachment(text: string, fileName: fileName)
            } else {
                if viewModel.inputText.isEmpty {
                    viewModel.inputText = string
                } else {
                    viewModel.inputText += (viewModel.inputText.hasSuffix(" ") ? "" : " ") + string
                }
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func chatPasteDestination(onPasteImage: @escaping (UIImage) -> Void) -> some View {
        if #available(iOS 27.0, *) {
            self.pasteDestination(for: Data.self) { items in
                for data in items {
                    if let image = UIImage(data: data) {
                        onPasteImage(image)
                    }
                }
            }
        } else {
            self.dropDestination(for: Data.self) { items, _ in
                var found = false
                for data in items {
                    if let image = UIImage(data: data) {
                        onPasteImage(image)
                        found = true
                    }
                }
                return found
            }
        }
    }
}
