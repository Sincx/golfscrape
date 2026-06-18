require "spec_helper"
require_relative "../content_store"

RSpec.describe ContentStore do
  let(:client)   { instance_double("Anthropic::Client") }
  let(:memories) { instance_double("Anthropic::Beta::MemoryStores::Memories") }
  let(:store_id) { "memstore_01" }
  subject(:store) { described_class.new(client: client, store_id: store_id) }

  before do
    stores = instance_double("Anthropic::Beta::MemoryStores")
    allow(client).to receive(:beta).and_return(double(memory_stores: stores))
    allow(stores).to receive(:memories).and_return(memories)
  end

  describe "#fetch" do
    context "when page exists" do
      let(:memory) do
        double(
          type: "memory",
          path: "/pages/golf/courses.md",
          content: "# Courses\n...",
          id: "mem_01",
          content_sha256: "abc123"
        )
      end

      before do
        allow(memories).to receive(:list)
          .with(store_id, path_prefix: "/pages/golf/courses.md", view: "full")
          .and_return([memory])
      end

      it "returns the page data" do
        result = store.fetch("golf", "courses")
        expect(result[:content]).to eq("# Courses\n...")
        expect(result[:sha256]).to   eq("abc123")
      end
    end

    context "when page does not exist" do
      before { allow(memories).to receive(:list).and_return([]) }

      it "returns nil" do
        expect(store.fetch("golf", "missing")).to be_nil
      end
    end
  end

  describe "#upsert" do
    context "when page does not exist" do
      before do
        allow(memories).to receive(:list).and_return([])
        allow(memories).to receive(:create)
      end

      it "delegates to create" do
        store.upsert("golf", "courses", "# New")
        expect(memories).to have_received(:create)
          .with(store_id, path: "/pages/golf/courses.md", content: "# New")
      end
    end
  end
end
